# Security policy

## Reporting a vulnerability

Please **do not open a public issue** for a security problem.
Use GitHub's private reporting instead: **Security** tab > **Report a vulnerability**.

## Supported versions

Only the latest version receives security fixes.

## Design principles

- The app runs with your normal user rights, never as administrator, and does not ask for Full Disk Access.
- It starts one program, the `rsync` of macOS, directly: no shell, no script.
- Your home folder is only read, except for the app's own settings in `~/Library/Application Support`.
- On the disk, it deletes only folders of its own backup folder whose name is an exact backup date. Everything else is left alone.
- A copy is written under a temporary name and renamed only when complete.
- It never uses the network.
