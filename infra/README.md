# What runs outside of the app

[OpenTofu](https://opentofu.org) looks after everyfin.org at Cloudflare. A change goes through a pull request that shows its plan. It is applied by hand once that is merged.

| Folder | What it looks after | Its key |
| --- | --- | --- |
| `domain` | The records of everyfin.org, and the files of `site/public` there, with their headers | The one that `access` makes: the records of this domain, the files of this Worker, nothing else |
| `access` | That key, the Worker that hands out the files, and its tie to the domain | One of the account that may make others. Only needed when something in this folder changes |

```sh
export AWS_ENDPOINT_URL_S3=… AWS_ACCESS_KEY_ID=… AWS_SECRET_ACCESS_KEY=…   # The bucket with the states
export TF_CLI_ARGS_init=-backend-config=bucket=…
export TF_VAR_state_passphrase=…
export CLOUDFLARE_API_TOKEN=…
tofu -chdir=infra/domain init
tofu -chdir=infra/domain plan
```

- From nothing it takes `access`, `domain`, and `access` again: Cloudflare ties a domain to a Worker only once that has files.
- Whoever can read the states has the key for `domain`: `tofu -chdir=infra/access output -raw domain_token`.
- The states are encrypted with a passphrase of this project, and lie in the folder `everyfin/` of a bucket that other projects use as well.
- No ID of an account, no name of a bucket and no key belongs into this folder: the repository is public. GitHub has none of them either, so nothing there can change the domain.
