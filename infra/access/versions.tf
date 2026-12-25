terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.30.0"
    }
  }
}

# CLOUDFLARE_API_TOKEN: a key of the account that may make others. Only this folder needs it, and only when something here changes.
provider "cloudflare" {}
