# Guia do desktop-base

Este guia prepara o Arch para receber um ambiente de desktop, sem instalar um: nada de compositor, shell, gerenciador de login, backend de portal específico nem agente de polkit. Isso pertence ao passo do desktop, seja ele qual for. O que entra aqui é o substrato que todo desktop espera encontrar: rede e ferramentas de terminal, manutenção, hardware, gráficos sem driver de fabricante, áudio, Bluetooth, fontes, Flatpak, AUR em chroot limpo e a decisão de memória que ficou pendente no guia de instalação.

Ele parte do sistema instalado pelo [passo a passo de instalação](./instalacao-arch.md), com o [TPM 2.0](./tpm-2.0.md), o [Snapper](./snapper.md) e a [NVIDIA](./nvidia.md) configurados. Como o `snap-pac` já está ativo, cada transação abaixo ganha o seu par de snapshots — e os pacotes vão numa transação só, para o par ser um só.

## Pacotes

Tudo numa transação só, para o `snap-pac` fotografar o desktop-base inteiro num par de snapshots, e não um par por categoria. As linhas do comando são as categorias, nesta ordem:

- Desenvolvimento sem `base-devel` no sistema principal — pacotes do AUR compilam num chroot limpo com o `devtools`, e o chroot carrega o próprio `base-devel` —;
- Rede;
- Ferramentas de terminal;
- Manutenção;
- Hardware e sistemas de arquivos;
- Gráficos sem driver de fabricante;
- Áudio, Bluetooth e codecs;
- Suporte a desktop com o backend de portal GTK como genérico de reserva;
- Fontes;
- `zram-generator` da seção de memória.

```bash
sudo pacman -S --needed \
    devtools git \
    bind curl openssh rsync traceroute wget \
    7zip bash-completion btop fastfetch fd fzf jq less lsof plocate ripgrep tree \
    arch-audit pacman-contrib rebuild-detector ufw \
    ddcutil exfatprogs fwupd lm_sensors pciutils power-profiles-daemon smartmontools udisks2 usbutils \
    lib32-mesa lib32-vulkan-icd-loader libva-utils mesa mesa-utils vulkan-icd-loader vulkan-tools xorg-xwayland \
    alsa-utils bluetui bluez bluez-utils ffmpeg gst-libav gst-plugins-bad gst-plugins-good gst-plugins-ugly lib32-pipewire pipewire pipewire-alsa pipewire-audio pipewire-jack pipewire-pulse realtime-privileges wiremix wireplumber \
    flatpak gnome-keyring gvfs hicolor-icon-theme libnotify polkit xdg-desktop-portal xdg-desktop-portal-gtk xdg-user-dirs xdg-utils \
    awesome-terminal-fonts cantarell-fonts gsfonts inter-font noto-fonts noto-fonts-cjk noto-fonts-emoji otf-font-awesome ttf-arphic-ukai ttf-arphic-uming ttf-bitstream-vera ttf-dejavu ttf-droid ttf-lato ttf-liberation ttf-nerd-fonts-symbols ttf-opensans ttf-ubuntu-font-family \
    zram-generator
```

## Diretórios do usuário e banco do plocate

```bash
xdg-user-dirs-update
sudo systemctl start plocate-updatedb.service
```

## Firewall

Negar entrada, permitir saída e ligar. Sem regra de SSH: o `sshd` não é ativado.

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw --force enable
```

## Timers e serviços

Limpeza semanal do cache de pacotes, perfis de energia e Bluetooth:

```bash
sudo systemctl enable --now paccache.timer
sudo systemctl enable --now power-profiles-daemon.service
sudo systemctl enable --now bluetooth.service
```

O `realtime-privileges` só funciona com o usuário no grupo `realtime`, a partir do próximo login:

```bash
sudo usermod -aG realtime "$USER"
```

O PipeWire roda como serviço de usuário:

```bash
systemctl --user enable --now pipewire.service pipewire-pulse.service wireplumber.service
```

## Memória: zram e systemd-oomd

A decisão que ficou fora do guia de instalação entra aqui: swap comprimida em RAM com o `zram-generator` e o `systemd-oomd` vigiando pressão de memória. Com 32 GiB de RAM, o dispositivo zram fica com metade disso como capacidade descomprimida. Zram não serve para hibernação.

```bash
sudo vim /etc/systemd/zram-generator.conf
```

E no arquivo:

```ini
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
```

Ajuste o comportamento do kernel para swap em RAM:

```bash
sudo vim /etc/sysctl.d/99-zram.conf
```

E no arquivo:

```ini
vm.swappiness = 180
vm.page-cluster = 0
```

O `systemd-oomd` só vigia unidades que pedem, com `ManagedOOMMemoryPressure=kill`, e precisa da contabilidade de memória ligada. Configure os dois:

```bash
sudo mkdir -p /etc/systemd/system.conf.d
sudo vim /etc/systemd/system.conf.d/memory-accounting.conf
```

E no arquivo:

```ini
[Manager]
DefaultMemoryAccounting=yes
```

```bash
sudo mkdir -p /etc/systemd/system/user.slice.d
sudo vim /etc/systemd/system/user.slice.d/oomd.conf
```

E no arquivo:

```ini
[Slice]
ManagedOOMMemoryPressure=kill
ManagedOOMMemoryPressureLimit=40%
```

Ative o oomd. O dispositivo zram nasce no próximo boot; para conferir sem reiniciar, inicie a unidade gerada:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now systemd-oomd.service
sudo systemctl start systemd-zram-setup@zram0.service
zramctl
swapon --show
oomctl
```

## AUR com paru em chroot limpo

O repositório local fica em `/var/cache/paru/pkg`, no subvolume `@cache`, para os pacotes compilados ficarem fora dos snapshots, como o cache do pacman. Ele precisa ser gravável pelo usuário, porque o paru adiciona pacotes sem sudo:

```bash
sudo install -d -o "$USER" /var/cache/paru/pkg
repo-add /var/cache/paru/pkg/aur.db.tar.gz
```

O banco precisa existir desde o começo, mesmo vazio: sem ele, toda transação do pacman falha com erro de banco do repositório `aur`.

Edite o `/etc/pacman.conf` só nas diferenças, como no guia de instalação: acrescente os dois `CacheDir` na seção `[options]` e o repositório `[aur]` antes do `[core]`.

```bash
sudo vim /etc/pacman.conf
```

Trechos a acrescentar:

```ini
[options]
CacheDir = /var/cache/pacman/pkg/
CacheDir = /var/cache/paru/pkg/

[aur]
SigLevel = PackageOptional DatabaseOptional
Server = file:///var/cache/paru/pkg
```

O paru vem do AUR, então a primeira compilação é manual, no chroot limpo. Daí em diante, ele compila e atualiza tudo, inclusive a si mesmo:

```bash
mkdir -p "$HOME/.cache/paru/clone"
git clone https://aur.archlinux.org/paru.git "$HOME/.cache/paru/clone/paru"
cd "$HOME/.cache/paru/clone/paru"
extra-x86_64-build
cp ./*.pkg.tar.zst /var/cache/paru/pkg/
repo-add /var/cache/paru/pkg/aur.db.tar.gz /var/cache/paru/pkg/paru-*.pkg.tar.zst
sudo pacman -Sy --needed paru
cd "$HOME"
```

Configure o paru para repositório local e compilação em chroot. Os clones ficam no padrão, em `~/.cache/paru`:

```bash
mkdir -p "$HOME/.config/paru"
vim "$HOME/.config/paru/paru.conf"
```

E no arquivo:

```ini
[options]
LocalRepo
Chroot
CleanAfter
```

Pacotes do AUR que todo desktop compartilha, já pelo paru:

```bash
paru -S --needed ttf-ms-fonts
```

Com isso, o sistema está pronto para receber o desktop em si, que é o próximo passo e fica fora deste guia.
