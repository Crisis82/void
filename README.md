# Crisis82 Void repository

An XBPS repository with packages that Void Linux does not ship as binaries.
A GitHub workflow keeps it up to date by itself: it checks for new releases every day, updates the templates, builds the new versions and publishes them.

## Install

Add the repository and sync it:
```sh
echo 'repository=https://github.com/Crisis82/void/releases/download/repository-x86_64' | sudo tee /etc/xbps.d/crisis82.conf
sudo xbps-install -S
```
On the first sync xbps asks to import the repository's signing key: accept it, and from then on every package is verified against that key.

Then install packages as usual, for example `sudo xbps-install discord`.

## Packages

| Package | Description | Updates come from |
|---|---|---|
| `ags` | Aylur's GTK Shell, a widget system for Wayland | GitHub releases |
| `calci` | Markdown TUI renderer with math support | GitHub releases |
| `discord` | Discord client | void-packages template |
| `spotify` | Spotify client | void-packages template |
| `teams-for-linux` | Unofficial Microsoft Teams client | GitHub releases |
| `webcord` | Discord and Spacebar client based on Electron | GitHub releases |

`discord` and `spotify` are in the official void-packages, but they are **restricted** (their license does not allow Void to distribute them), so Void publishes no binaries for them.
Here their templates are copied from void-packages as soon as Void updates them, and the packages are built from those.

## How the updates work

Everything happens in the workflow `.github/workflows/repository.yml`, which runs every day, on every push to `main` that touches the packages or the scripts, and on demand from the Actions tab.
Each job calls one script in `ci/`, so the same steps can also run on a Void machine:

1. **`ci/update.sh`** brings the templates up to date.
   The packages listed in `upstream-templates.txt` are copied from void-packages when its version is newer.
   For the others, `xbps-src update-check` looks for a newer release; when there is one, the script sets the new version, downloads the source to compute its checksum, and commits the template.
2. **`ci/plan.sh`** decides what to build, by comparing each template with what is published.
   A package is built when its version is not the published one, or when the published package no longer installs on current Void.
   The second case happens when a library it links to changes version in Void (a soname bump): the template gets a revision bump, so the rebuilt package replaces the broken one on every system.
   Before a build, the checksum in the template is checked against the real source file: when upstream replaced the file without a new version, which also happens to void-packages templates, the checksum is updated and the run shows a warning.
   **`ci/push.sh`** then pushes the template commits; if someone pushed to `main` during the run, it rebases on top of it first.
3. **`ci/build.sh`** builds each package with `xbps-src`, in its own job, so one failure does not stop the others.
4. **`ci/publish.sh`** adds the new packages to the GitHub release that serves the repository, signs the index again and removes the old files.
   New files are uploaded before old ones are removed, so the repository stays usable during the upload.
5. **`ci/report.sh`** writes a summary of the run and keeps one GitHub issue open for each package that fails.

Since the workflow compares with what is actually published, nothing gets lost: a package that failed today is tried again tomorrow, without any manual step.
Network operations (mirrors, downloads, GitHub) are tried up to 3 times before they count as a failure, so a server that hiccups does not open an issue.

## When something fails

A failing package gets an issue labelled `automation`, titled `<package>: automatic update failing`.
The issue says what failed, who caused it (upstream, Void, the template, or this repository) and where, with the relevant part of the log and a link to the run.
The previous version of the package stays published, so users keep a working package in the meantime.

Most failures are fixed by editing the template named in the issue and pushing it to `main`: the push starts a new run, and the issue closes by itself when the package goes through.

Note that GitHub turns off scheduled workflows after 60 days without commits.
The update commits normally prevent that, but after a long quiet period it's worth checking that the workflow is still enabled in the Actions tab.

The actions used by the workflow are pinned to exact commits, so a changed action cannot slip in unnoticed.
Dependabot (`.github/dependabot.yml`) opens one pull request a month when they have new versions at least 5 days old: merging it is the only manual step, and it keeps the workflow from breaking when GitHub retires old action runtimes.

## Adding a package

Add its template in `srcpkgs/<package>/template`, written as for void-packages, and push it.
The next run builds and publishes it.

If the package is released on GitHub, also add an `update` file next to the template, so that `update-check` follows only stable releases (git tags include pre-releases too):
```sh
site="${homepage}/releases/latest"
pattern='/releases/tag/v\K[\d.]+'
```

If the package is a restricted one from void-packages, there is no need to write a template: add its name to `upstream-templates.txt` and the next run copies it.

To remove a package, delete its folder in `srcpkgs/` (or its line in `upstream-templates.txt` together with its folder): the next run removes it from the repository.

## Building locally

On a Void machine, `ci/build.sh` builds one package exactly as the workflow does:
```sh
ci/build.sh webcord
```
The first run clones void-packages into `void-packages/` and sets up its build environment, which takes a few minutes; the package ends up in `out/`.

## Signing key

The repository is signed with an RSA key stored in the secret `PRIV_KEY`.
To create a new one:
```sh
ssh-keygen -t rsa -b 4096 -m PEM -f ~/.ssh/xbps-repo-signing -N ''
gh secret set PRIV_KEY --repo Crisis82/void < ~/.ssh/xbps-repo-signing
```
If the key has a passphrase, store it in the secret `PRIV_KEY_PASSPHRASE` too.
Note that a new key means every user has to import it again: xbps refuses the repository until the old key is removed from `/var/db/xbps/keys/`.
