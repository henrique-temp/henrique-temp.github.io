# esp-backup


Version 0.3.0.
Copy the ESP, restore the ESP. Covers UKIs, `loader.conf`, boot entries and signed snapshot addons — the half of the boot outside Btrfs. Snapshots themselves are not included.

## Install

```bash
sudo tar -xzf esp-backup-0.3.0.tar.gz -C / --strip-components=1
```
