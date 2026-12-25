# Hands out the files of site/public and runs no code. infra/domain puts them there.
resource "cloudflare_worker" "site" {
  account_id = local.account
  name       = "everyfin-org"

  subdomain = {
    enabled          = false
    previews_enabled = false
  }
}

# A key for a single Worker cannot tie it to a domain, so this is here.
resource "cloudflare_workers_custom_domain" "site" {
  account_id = local.account
  zone_id    = local.everyfin_org
  hostname   = "everyfin.org"
  service    = cloudflare_worker.site.name
}
