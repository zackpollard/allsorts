# infra/access has the Worker itself. A change of a file makes a new version.
resource "cloudflare_worker_version" "site" {
  account_id         = local.account
  worker_id          = "everyfin-org"
  compatibility_date = "2026-12-25"

  assets = {
    directory = "${path.module}/../../site/public"
    config    = { not_found_handling = "404-page" }
  }

  # Beside the folder and not in it: the provider would hand it out like any other file, and do nothing it says.
  modules = [{
    name         = "_headers"
    content_type = "text/plain"
    content_file = "${path.module}/../../site/_headers"
  }]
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
