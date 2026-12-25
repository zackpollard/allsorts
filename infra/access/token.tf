data "cloudflare_zones" "everyfin_org" {
  name = "everyfin.org"
}

data "cloudflare_account_api_token_permission_groups_list" "zone" {
  account_id = local.account
  scope      = "com.cloudflare.api.account.zone"
}

locals {
  account      = one(data.cloudflare_zones.everyfin_org.result[*].account.id)
  everyfin_org = one(data.cloudflare_zones.everyfin_org.result[*].id)
  permissions  = { for group in data.cloudflare_account_api_token_permission_groups_list.zone.result : group.name => group.id }
}

# It may read this one zone and change its records. It cannot sell, move or delete the domain, and no other domain of the
# account is in its reach.
resource "cloudflare_account_token" "domain" {
  account_id = local.account
  name       = "everyfin.org records"

  policies = [{
    effect            = "allow"
    permission_groups = [for name in ["DNS Write", "Zone Read"] : { id = local.permissions[name] }]
    resources         = jsonencode({ "com.cloudflare.api.account.zone.${local.everyfin_org}" = "*" })
  }]
}

output "domain_token" {
  description = "CLOUDFLARE_API_TOKEN for infra/domain."
  value       = cloudflare_account_token.domain.value
  sensitive   = true
}
