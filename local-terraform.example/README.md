# EOCAlert Local Terraform

Your municipality's own Terraform settings for [`eocalert`](https://github.com/EOCAlert/eocalert). **Keep this private.**

This folder goes inside the `eocalert` folder, in a folder named `local-terraform`, which `eocalert` ignores. Pulling a new version of `eocalert` never touches it.

| Folder | What it holds |
|---|---|
| `<name>/` | The settings for one install, such as `gcp-stg` |

No passwords, keys or tokens go here.

To save it and share it with your team, make it its own private Git repo: run `git init -b main` in `local-terraform`, then push it to a new **private** repository. A teammate clones that repository into their own `eocalert` folder, naming it `local-terraform`.

To set up an install, start with the steps at the top of its `main.tf`: `gcp-stg/` is for Google Cloud, and `aws-fargate-stg/` for AWS.
