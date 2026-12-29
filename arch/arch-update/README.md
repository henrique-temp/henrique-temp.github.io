# arch-update


Version 0.3.2.
`pacman -Syu` with a safety net: pins a named snapshot before updating, checks the next boot, releases the pin on a good boot and leaves a boot-once warning at login on a bad one. Nothing is undone by itself.
