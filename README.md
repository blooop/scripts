# scripts

Install and setup scripts for a fresh Xubuntu 26.04 machine. `setup.sh` is the
entry point. Its header lists the modes and the environment variables.
`autoinstall/README.md` covers the installer, and `test/README.md` the VM test.

## Quick start

New laptop, from the Xubuntu 26.04 installer:

1. Boot the Xubuntu 26.04 USB stick and double-click **Install Xubuntu** on the
   live desktop.
2. Click **Next** until the installer asks "How would you like to install
   Xubuntu?". Connect to the Wi-Fi on the way: the next step downloads a file.
3. Choose **Automated with autoinstall file**, type this URL with the
   `https://`, and click **Import**:

   ```
   https://blooop.github.io/scripts/ai
   ```

4. Answer the pages that remain: Wi-Fi, disk, encryption, and your account
   (name, computer name, user name, password).
5. At the first login, a terminal opens and runs `setup.sh`.

An installed machine with no setup yet: open a terminal and run

```
wget -qO- https://blooop.github.io/scripts/setup | bash
```

`autoinstall/README.md` has each installer screen in detail.

## Bitwarden items that setup.sh reads

`setup.sh` unlocks the Bitwarden CLI before any other login, then reads the items
below. Each item is optional. When an item is missing, the step asks you or opens
the browser, the same as with no vault.

`setup.sh` looks up each item by its exact name and type. If the vault has no
item with that name and type, or more than one, it says so and does not use any
of them. An item called `old setup accounts` does not count as `setup accounts`.
If `bw` cannot list the items, because the vault is locked or the network is
down, `setup.sh` says that, and not that the item is missing.

### `setup accounts` (secure note)

The Google accounts to sign in to. One account per line, as `<kind> <email>`:

```
# lines that start with # are comments; blank lines are fine
google you@example.com
google you@work.example.com
gcloud you@work.example.com
docker-registry europe-docker.pkg.dev
gdrive personal you@example.com
gdrive work you@work.example.com
```

- `google`: Chrome opens the Google sign-in page with this email filled in, one
  account at a time, and waits for Enter before it opens the next one. All the
  accounts go into one Chrome profile. With the Bitwarden extension, sign
  in with the passkey that it offers. Log in to the extension first; "Log in with
  device" saves typing the master password again. Without it, use the password.
  After you press Enter for an account, `setup.sh` writes its email to
  `~/.local/state/setup/google-signed-in`, and a later run skips that account.
  If the sign-in fails, type `s` and Enter: `setup.sh` goes on to the next
  account and does not write the email, so the next run asks again.
  Set `SETUP_SIGNIN_AGAIN=1` to sign in to every account again.
- `gcloud`: the account for `login_gcloud.sh` (ticked by default on a first run).
  It runs `gcloud auth login --update-adc <email>`, once per `gcloud` line.
  Each run makes its account the active one and writes the application default
  credentials, so the last `gcloud` line wins. Most people need only one.
- `docker-registry`: a registry host, such as an Artifact Registry
  `<region>-docker.pkg.dev`. After the gcloud login, `setup.sh` runs
  `gcloud auth configure-docker` for these hosts, so `docker pull` from them
  uses the gcloud account. Without it, the pull fails with "Unauthenticated
  request".
- `gdrive <label> <email>`: a Google Drive to mount at `~/gdrive-<label>`, as
  the rclone remote `gdrive-<label>:`. A label is 1 to 31 characters of `a-z`,
  `0-9` and `-`, and starts with a letter or digit. Use each label once. See
  [Google Drive mounts](#google-drive-mounts).

A line that does not fit gets a warning with its line number and is skipped.

The menu item `install_bitwarden_extension.sh` (ticked by default) makes Chrome
install the Bitwarden extension at its next start. It writes a managed policy to
`/etc/opt/chrome/policies/managed/bitwarden.json`, after the Chrome step and
before the sign-in. Untick it on a machine that does not use the extension; then
sign in with the password. You can turn the extension off in `chrome://extensions`,
but Chrome will not remove it while the policy file is there. Unticking the item
later does not delete the file. Delete the file to remove the extension.

### `github token` (login)

The password field holds a GitHub personal access token (classic) with the scopes
`repo`, `read:org`, `gist` and `admin:public_key`. `setup.sh` gives it to
`gh auth login --with-token` on stdin, then runs `gh auth setup-git`. Without
`admin:public_key`, `gh` cannot upload the new SSH key, and `setup.sh` falls back
to a browser login to get that scope. A fine-grained token works for the login,
but `gh` warns that some commands fail with one. If `gh` refuses the token, the
usual browser login runs.

### `rclone gdrive oauth` (login)

Your own Google OAuth client for the Drive mount. The username is the client ID
(`123456789012-abc.apps.googleusercontent.com`), the password is the client
secret. All drives use this one client. The Drive login still opens the browser
once per drive to give rclone access.

### Google Drive mounts

The menu item `gdrive` mounts Google Drives with rclone, one per Google account.

1. At the login stage, `setup.sh` shows the `gdrive` lines of `setup accounts` as
   a checklist. The first time, every drive is ticked. Later runs tick the drives
   that you ticked the last time (`gdrive=` in `~/.config/setup/choices`).
   Without `gdrive` lines, `setup.sh` asks for one label (default `personal`).
2. For each ticked drive, `setup.sh` writes the remote `gdrive-<label>` into
   `rclone.conf` (mode 600), then opens the browser. Sign in with the email that
   `setup.sh` shows. A remote that already works is not changed.
3. For each drive that logged in, `setup.sh` enables the systemd user unit
   `rclone-gdrive@<label>.service` from the dotfiles. It mounts the drive at
   `~/gdrive-<label>` now and at each login.

One drive that fails, for example because a Workspace admin blocks the OAuth
client, does not stop the others. The summary has one `gdrive-login-<label>` and
one `gdrive-mount-<label>` line per drive. `SETUP_UNATTENDED=1` skips the Drive
logins.

After setup, the `gdrive` command from the dotfiles turns mounts on and off:
`gdrive list`, `gdrive on <label>`, `gdrive off <label>`, `gdrive login <label>`.
On a machine with the older single remote `gdrive:` at `~/gdrive`, run
`gdrive migrate <label>` once.

### `zerotier networks` (secure note)

One network per line, as `<label> <16-hex-digit network ID>`:

```
home 0123456789abcdef
lab fedcba9876543210
```

`setup.sh` shows the labels as a checklist and joins the networks you tick.
