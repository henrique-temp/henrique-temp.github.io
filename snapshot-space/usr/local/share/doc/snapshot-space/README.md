# snapshot-space


Version 0.2.0.
What the snapshots hold: root and ESP usage, every snapshot with its pinned state, and exclusive space per snapshot when Btrfs quotas are on.

Snapper is an optional dependency: without it, the report is root and ESP usage only.

## Install

```bash
sudo tar -xzf snapshot-space-0.2.0.tar.gz -C / --strip-components=1
```
