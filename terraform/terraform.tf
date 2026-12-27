terraform {
  required_version = ">= 1.12.2"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }

    # Only the modules use these. They're listed here so that "terraform test"
    # can replace them.
    # tflint-ignore: terraform_unused_required_providers
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
    # tflint-ignore: terraform_unused_required_providers
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 8.12"
    }
    # tflint-ignore: terraform_unused_required_providers
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }

    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }
}
