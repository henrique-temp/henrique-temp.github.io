# arch-drift

What changed outside the scripts. Compares explicit packages and enabled services with the manifest the arch-scripts set declares, and `/etc` with snapshot 1, the pinned fresh install. Reports only; it never changes anything.

Accepted drift goes in `/etc/arch-drift.ignore`, one package, service or path per line.
