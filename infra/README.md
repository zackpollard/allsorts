# What runs outside of the app

[OpenTofu](https://opentofu.org) looks after everyfin.org at Cloudflare. A change goes through a pull request that shows its plan, and is applied once it is merged.

```sh
export CLOUDFLARE_API_TOKEN=… AWS_ENDPOINT_URL_S3=… AWS_ACCESS_KEY_ID=… AWS_SECRET_ACCESS_KEY=… TF_VAR_state_passphrase=…
tofu -chdir=infra init
tofu -chdir=infra plan
```

- The token reaches this one domain. The state is encrypted and in a bucket of its own.
- No ID of an account and no key belongs into this folder: the repository is public.
