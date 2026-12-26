# ---------------------------------------------------------------------------
# The network that the agents' traffic comes out in. It has no route to the
# internet. Google APIs are reached on private addresses, which also keeps the
# traffic inside a VPC Service Controls perimeter.
# ---------------------------------------------------------------------------

locals {
  restricted_range = "199.36.153.4/30"
  restricted_ips   = ["199.36.153.4", "199.36.153.5", "199.36.153.6", "199.36.153.7"]

  # These hosts aren't part of the restricted range, so each gets an address in
  # our own subnet.
  regional_apis = var.private_network ? {
    gemini      = "aiplatform.${var.model_location}.rep.googleapis.com"
    model-armor = "modelarmor.${var.region}.rep.googleapis.com"
  } : {}

  google_zones = var.private_network ? {
    googleapis = "googleapis.com."
    cloud-run  = "run.app."
  } : {}
}

resource "google_compute_network" "agents" {
  #checkov:skip=CKV2_GCP_18:Nothing runs in this network, and its only route goes to Google APIs

  count = var.private_network ? 1 : 0

  project                         = var.project_id
  name                            = "${var.name_prefix}-agents"
  description                     = "Outbound traffic of the agents"
  auto_create_subnetworks         = false
  delete_default_routes_on_create = true
}

resource "google_compute_subnetwork" "agents" {
  count = var.private_network ? 1 : 0

  project                  = var.project_id
  region                   = var.region
  name                     = "${var.name_prefix}-agents"
  network                  = google_compute_network.agents[0].id
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = 1
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_route" "google_apis" {
  count = var.private_network ? 1 : 0

  project          = var.project_id
  name             = "${var.name_prefix}-google-apis"
  description      = "The only way out: Google APIs that support VPC Service Controls"
  network          = google_compute_network.agents[0].id
  dest_range       = local.restricted_range
  next_hop_gateway = "default-internet-gateway"
}

resource "google_dns_managed_zone" "google" {
  for_each = local.google_zones

  project     = var.project_id
  name        = "${var.name_prefix}-${each.key}"
  dns_name    = each.value
  description = "Sends ${trimsuffix(each.value, ".")} to the restricted range"
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.agents[0].id
    }
  }
}

resource "google_dns_record_set" "google_a" {
  for_each = google_dns_managed_zone.google

  project      = var.project_id
  managed_zone = each.value.name
  name         = each.key == "googleapis" ? "restricted.googleapis.com." : each.value.dns_name
  type         = "A"
  ttl          = 300
  rrdatas      = local.restricted_ips
}

resource "google_dns_record_set" "google_wildcard" {
  for_each = google_dns_managed_zone.google

  project      = var.project_id
  managed_zone = each.value.name
  name         = "*.${each.value.dns_name}"
  type         = "CNAME"
  ttl          = 300
  rrdatas      = [google_dns_record_set.google_a[each.key].name]
}

resource "google_compute_address" "regional" {
  for_each = local.regional_apis

  project      = var.project_id
  region       = var.region
  name         = "${var.name_prefix}-${each.key}"
  address_type = "INTERNAL"
  subnetwork   = google_compute_subnetwork.agents[0].id
}

resource "google_network_connectivity_regional_endpoint" "this" {
  for_each = local.regional_apis

  project           = var.project_id
  location          = var.region
  name              = "${var.name_prefix}-${each.key}"
  target_google_api = each.value
  access_type       = "REGIONAL"
  # The reservation itself. The bare IP address would be refused as taken.
  address    = google_compute_address.regional[each.key].id
  network    = google_compute_network.agents[0].id
  subnetwork = google_compute_subnetwork.agents[0].id
}

resource "google_dns_managed_zone" "regional" {
  for_each = local.regional_apis

  project     = var.project_id
  name        = "${var.name_prefix}-${each.key}"
  dns_name    = "${each.value}."
  description = "Private address of ${each.value}"
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.agents[0].id
    }
  }
}

resource "google_dns_record_set" "regional" {
  for_each = google_dns_managed_zone.regional

  project      = var.project_id
  managed_zone = each.value.name
  name         = each.value.dns_name
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_address.regional[each.key].address]
}

# For the optional rule engine, which writes its own address in here. The gateway
# learns about zones when it's created, so this one exists from the start.
resource "google_dns_managed_zone" "rules" {
  count = var.private_network ? 1 : 0

  project     = var.project_id
  name        = "${var.name_prefix}-rules"
  dns_name    = "rules.${var.name_prefix}.internal."
  description = "Private address of the rule engine"
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.agents[0].id
    }
  }
}

resource "google_compute_network_attachment" "gateway" {
  count = var.private_network ? 1 : 0

  project               = var.project_id
  region                = var.region
  name                  = "${var.name_prefix}-gateway"
  description           = "Where Agent Gateway enters the network"
  connection_preference = "ACCEPT_AUTOMATIC"
  subnetworks           = [google_compute_subnetwork.agents[0].id]
}
