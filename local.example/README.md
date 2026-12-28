# EOCAlert Local

Your municipality's own settings for [`eocalert`](https://github.com/EOCAlert/eocalert). **Keep this private.**

This folder goes inside the `eocalert` folder, in a folder named `local`, which `eocalert` ignores. Pulling a new version of `eocalert` never touches it.

| Folder | What it holds |
|---|---|
| `installs/<name>/` | Terraform settings for one install, such as `gcp-stg` |

No passwords, keys or tokens go here.

To save it and share it with your team, make it its own private Git repo: run `git init` in `local`, then push it to a new **private** repository. A teammate clones that repository into their own `eocalert` folder, naming it `local`.

To set up an install, start with the steps at the top of `installs/gcp-stg/main.tf`.
