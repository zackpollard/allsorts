terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.30.0"
    }
  }
}

# CLOUDFLARE_API_TOKEN: a token that reaches everyfin.org and nothing else.
provider "cloudflare" {}
