# infra/access has the Worker itself. A change of a file makes a new version.
resource "cloudflare_worker_version" "site" {
  account_id         = local.account
  worker_id          = "everyfin-org"
  compatibility_date = "2026-12-25"

  assets = {
    directory = "${path.module}/../../site/public"
  }
}

resource "cloudflare_workers_deployment" "site" {
  account_id  = local.account
  script_name = "everyfin-org"
  strategy    = "percentage"

  versions = [{
    percentage = 100
    version_id = cloudflare_worker_version.site.id
  }]
}
