# Agent notes

This is the home of the Automerge Swift package. Read [README.md](README.md) for what it does and [CONTRIBUTING.md](CONTRIBUTING.md) for how to build, test and regenerate the bindings.

## This repository is public

Everything pushed here is public at once, including branches, issues and pull requests.

- Write for a reader who knows only this package and Automerge. Don't name, link to or describe private repositories, or the internals of apps that use the package.
- Don't describe a security problem in an issue, commit or pull request. Tell Duncan privately first.
- Keep the package self-contained. Code for one app belongs in that app.

## Workflow

- Work on a branch and open a pull request against `duncan/automerge-swift`. It's a GitHub fork, so `gh` may choose `automerge/automerge-swift` instead. Pass `--repo duncan/automerge-swift`, or run `gh repo set-default duncan/automerge-swift` once in each clone.
- Never open a pull request or an issue upstream unless Duncan asks.
- Run `scripts/ci/run.sh` before asking for a merge. CI uses an older Xcode and can catch what a local run misses. It sometimes fails after 15 minutes because GitHub has no Mac free. Run it again.
- Merging to `main` needs Duncan's approval. Apps pin commits, so never squash, amend or rebase what's on `main`, and merge pull requests with a merge commit.
- Don't tag or publish a release unless Duncan asks.

## Automerge core

`rust/Cargo.toml` pins a [patched core](README.md#building-on-apple-platforms). Apps may pair this package with an Automerge version elsewhere, so say in the pull request when a change moves the pin.
