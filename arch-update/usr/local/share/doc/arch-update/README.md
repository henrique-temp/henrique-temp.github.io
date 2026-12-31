# arch-update


Version 0.4.0.
`pacman -Syu` with a safety net: pins a named snapshot before updating, checks the next boot, releases the pin on a good boot and leaves a boot-once warning at login on a bad one. Nothing is undone by itself.

## Install

```bash
sudo tar -xzf arch-update-0.4.0.tar.gz -C / --strip-components=1
sudo systemctl daemon-reload
sudo systemctl enable arch-update-check.service
```
