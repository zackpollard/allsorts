# The bucket is named when this is set up, see README.md.
terraform {
  backend "s3" {
    key    = "everyfin/access.tfstate"
    region = "auto"

    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
  }

  encryption {
    key_provider "pbkdf2" "everyfin" {
      passphrase = var.state_passphrase
    }

    method "aes_gcm" "everyfin" {
      keys = key_provider.pbkdf2.everyfin
    }

    state {
      method   = method.aes_gcm.everyfin
      enforced = true
    }

    plan {
      method   = method.aes_gcm.everyfin
      enforced = true
    }
  }
}

variable "state_passphrase" {
  description = "Encrypts the state and saved plans."
  type        = string
  sensitive   = true
}
