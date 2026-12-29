# Wires the modules into one claims desk.
#
# It deploys in two rounds. The first builds the base: keys, data, registry,
# screening and the app. The second starts once var.payouts_image points to a
# signed image in that registry, and adds the payout service, the gateway and
# the agents.

locals {
  labels = merge({
    app        = var.name_prefix
    data_class = "restricted"
    managed_by = "terraform"
  }, var.labels)

  image_ready = var.payouts_image != null

  # The names are fixed, so Terraform can plan before the workforce pool exists.
  staff = var.staff_sign_in == null ? { for member in var.staff : member => member } : { company = module.staff_sign_in[0].staff }
}

data "google_project" "this" {
  project_id = var.project_id
}

resource "google_project_service" "required" {
  for_each = toset([
    "agentregistry.googleapis.com",
    "aiplatform.googleapis.com",
    "artifactregistry.googleapis.com",
    "bigquery.googleapis.com",
    "binaryauthorization.googleapis.com",
    "billingbudgets.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudkms.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "cloudtrace.googleapis.com",
    "compute.googleapis.com",
    "containeranalysis.googleapis.com",
    "containerscanning.googleapis.com",
    "discoveryengine.googleapis.com",
    "dns.googleapis.com",
    "firestore.googleapis.com",
    "iam.googleapis.com",
    "iap.googleapis.com",
    "logging.googleapis.com",
    "modelarmor.googleapis.com",
    "monitoring.googleapis.com",
    "networkconnectivity.googleapis.com",
    "networksecurity.googleapis.com",
    "networkservices.googleapis.com",
    "run.googleapis.com",
    "storage.googleapis.com",
    "telemetry.googleapis.com",
  ])

  project            = var.project_id
  service            = each.key
  disable_on_destroy = false
}

# APIs that were just turned on can refuse calls for a few minutes.
resource "time_sleep" "apis" {
  create_duration = var.api_wait_duration

  depends_on = [google_project_service.required]
}

# ---------------------------------------------------------------------------
# Round 1: the base
# ---------------------------------------------------------------------------

module "keys" {
  source = "./modules/keys"

  project_id       = var.project_id
  project_number   = data.google_project.this.number
  region           = var.region
  app_location     = var.app_location
  name_prefix      = var.name_prefix
  protection_level = var.kms_protection_level
  labels           = local.labels

  depends_on = [time_sleep.apis]
}

module "claims_data" {
  source = "./modules/claims-data"

  project_id          = var.project_id
  region              = var.region
  name_prefix         = var.name_prefix
  kms_key             = module.keys.data_key
  firestore_own_key   = var.firestore_own_key
  sample_data         = "${path.module}/../data"
  deletion_protection = var.deletion_protection
  labels              = local.labels
}

module "images" {
  source = "./modules/images"

  project_id       = var.project_id
  region           = var.region
  name_prefix      = var.name_prefix
  kms_key          = module.keys.data_key
  image_signer_key = module.keys.image_signer_key
  labels           = local.labels
}

# The gateway and the app only accept templates in their own location.
module "screening" {
  source   = "./modules/screening"
  for_each = toset([var.region, var.app_location])

  project_id           = var.project_id
  location             = each.key
  name_prefix          = var.name_prefix
  injection_confidence = var.injection_confidence
  log_contents         = var.log_contents
  labels               = local.labels

  depends_on = [time_sleep.apis]
}

module "staff_sign_in" {
  source = "./modules/staff-sign-in"
  count  = var.staff_sign_in == null ? 0 : 1

  organization_id = var.organization_id
  pool_id         = var.staff_sign_in.pool_id
  staff_group     = var.staff_sign_in.staff_group
  oidc = {
    issuer    = var.staff_sign_in.issuer
    client_id = var.staff_sign_in.client_id
  }
}

module "app" {
  source = "./modules/app"

  project_id          = var.project_id
  project_number      = data.google_project.this.number
  app_location        = var.app_location
  name_prefix         = var.name_prefix
  kms_key             = module.keys.app_key
  wordings            = "${path.module}/../data/wordings"
  deletion_protection = var.deletion_protection
  labels              = local.labels
  staff               = local.staff
  workforce_pool      = one(module.staff_sign_in[*].pool)
  cloud_identity      = var.cloud_identity
}

# ---------------------------------------------------------------------------
# Round 2: payouts, gateway and agents
# ---------------------------------------------------------------------------

module "payouts" {
  source = "./modules/payouts"
  count  = local.image_ready ? 1 : 0

  project_id             = var.project_id
  project_number         = data.google_project.this.number
  region                 = var.region
  name_prefix            = var.name_prefix
  image                  = var.payouts_image
  kms_key                = module.keys.data_key
  dataset_id             = module.claims_data.dataset_id
  databases              = module.claims_data.databases
  approvers              = var.approvers
  auto_approve_limit_usd = var.auto_approve_limit_usd
  daily_cap_usd          = var.daily_cap_usd
  private_network        = var.private_network
  deletion_protection    = var.deletion_protection
  labels                 = local.labels

  # Cloud Run checks the signature when it starts the image.
  depends_on = [module.images]
}

module "gateway" {
  source = "./modules/gateway"
  count  = local.image_ready ? 1 : 0

  project_id      = var.project_id
  project_number  = data.google_project.this.number
  region          = var.region
  app_location    = var.app_location
  model_location  = var.model_location
  name_prefix     = var.name_prefix
  payouts_url     = module.payouts[0].tools_url
  templates       = module.screening[var.region].templates
  enforce         = var.enforce_access_rules
  private_network = var.private_network
  subnet_cidr     = var.subnet_cidr
  labels          = local.labels
}

module "agents" {
  source = "./modules/agents"
  count  = local.image_ready ? 1 : 0

  project_id      = var.project_id
  project_number  = data.google_project.this.number
  organization_id = var.organization_id
  region          = var.region
  name_prefix     = var.name_prefix
  source_dir      = "${path.module}/../agents"
  model           = var.model
  model_location  = var.model_location
  kms_key         = module.keys.agents_key
  gateway         = module.gateway[0].gateway
  templates       = module.screening[var.region].templates
  dataset         = module.claims_data.dataset
  dataset_id      = module.claims_data.dataset_id
  wordings_index  = module.app.data_store
  payouts_service = module.payouts[0].tools_service
  payouts_url     = module.payouts[0].tools_url
  log_contents    = var.log_contents
  min_instances   = var.min_instances
  labels          = local.labels
}

module "access_rules" {
  source = "./modules/access-rules"
  count  = local.image_ready ? 1 : 0

  project_id     = var.project_id
  name_prefix    = var.name_prefix
  destinations   = module.gateway[0].destinations
  principals     = module.agents[0].principals
  blocked_agents = var.blocked_agents
}

module "plain_language_rules" {
  source = "./modules/plain-language-rules"
  count  = local.image_ready && length(var.plain_language_rules) > 0 ? 1 : 0

  project_id     = var.project_id
  project_number = data.google_project.this.number
  region         = var.region
  name_prefix    = var.name_prefix
  gateway        = module.gateway[0].gateway
  network        = module.gateway[0].network
  agent_names    = module.agents[0].names
  rules          = var.plain_language_rules
  enforce        = var.enforce_access_rules
}

module "monitoring" {
  source = "./modules/monitoring"
  count  = local.image_ready ? 1 : 0

  project_id     = var.project_id
  project_number = data.google_project.this.number
  region         = var.region
  name_prefix    = var.name_prefix
  alert_email    = var.alert_email
  budget         = var.budget
  retention_days = var.audit_retention_days
  dataset_id     = module.claims_data.dataset_id
  gateway_name   = module.gateway[0].gateway_name
  labels         = local.labels
}
