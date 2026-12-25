# The provider has no resource for registrations, so the domain itself was registered through Cloudflare's
# Registrar API on 2026-12-25, with automatic renewal. Everything else about it is here.
data "cloudflare_zones" "everyfin_org" {
  name = "everyfin.org"
}

locals {
  account      = one(data.cloudflare_zones.everyfin_org.result[*].account.id)
  everyfin_org = one(data.cloudflare_zones.everyfin_org.result[*].id)
}

# The domain sends no mail, so nobody else may in its name.
resource "cloudflare_dns_record" "spf" {
  zone_id = local.everyfin_org
  name    = "everyfin.org"
  type    = "TXT"
  content = "\"v=spf1 -all\""
  ttl     = 1
}

resource "cloudflare_dns_record" "dmarc" {
  zone_id = local.everyfin_org
  name    = "_dmarc.everyfin.org"
  type    = "TXT"
  content = "\"v=DMARC1; p=reject; sp=reject; adkim=s; aspf=s\""
  ttl     = 1
}
