# Guia de Instalação do Arch Linux com secure boot, Btrfs e LUKS em single-boot ou dual-boot

Este guia vai direto ao ponto. Há de se levar em consideração algumas coisas, como:

1. Ele diverge do [Installation Guide](https://wiki.archlinux.org/title/Installation_guide) de algumas formas, como mudar a ordem de configuração de alguns pacotes (os configurando antes mesmo de instalar seus utilitários com o `pacstrap`);
2. Ele foi feito para disco SATA, no formato `/dev/sdX`. Em NVMe ou eMMC, as partições levam um `p` antes do número (`p1`, `p2`...) e este guia não cobre esse caso;
3. No dual-boot, o Windows é instalado **depois** do Arch, na metade do disco reservada para ele;
4. A raiz Btrfs viverá dentro de um contêiner LUKS2. Os subvolumes de `/home`, cache, logs, Flatpak, machines e portables ficam fora dos snapshots, para um rollback do sistema não arrastar esses dados junto; o `@.snapshots`, montado em `/.snapshots`, já segue o layout que o Snapper espera. A compressão é `zstd:5` em tudo: comprime mais, ao custo de mais CPU — `zstd:3` seria o meio-termo;
5. O boot é por UKI com o `systemd-boot`, sem edição de parâmetros no menu (`editor no`). A recuperação passa pelos modos de emergência e recuperação do systemd, com o root bloqueado e sem senha de root;
6. Não há swap, zram nem `systemd-oomd` neste guia; essa decisão fica para o guia de desktop. A manutenção periódica fica com os timers de scrub do Btrfs, de `fstrim` e, no modo automático de mirrorlist, do Reflector;
7. O relógio de hardware (RTC) fica em UTC. No dual-boot, o Windows precisa do ajuste de registro indicado na seção de timezone, senão o relógio dele aparece deslocado a cada troca de sistema;
8. O Secure Boot é parte da instalação, não uma etapa posterior: as chaves próprias são criadas e cadastradas ainda no chroot, junto com as chaves da Microsoft, para o Windows em dual-boot e a ROM de opção da placa de vídeo continuarem validando, e o primeiro boot do sistema instalado já sobe com o Secure Boot ativo. O caminho é o processo assistido com `sbctl` da ArchWiki; o caminho assistido do systemd é mais curto, mas não cadastra os certificados da Microsoft. Como o `systemd-boot-update` copia um binário novo do bootloader para a ESP a cada atualização, a cópia que o `bootctl` prefere é assinada gerando o arquivo `.signed`, senão a atualização troca o binário assinado por um não assinado. Junto com as chaves do Secure Boot já nasce a chave de assinatura de PCR que o guia do TPM 2.0 vai usar. Não há backup das chaves fora do PC: o processo assistido da ArchWiki não inclui esse passo, as chaves vivem na raiz cifrada e perdê-las se resolve voltando ao Setup Mode, criando chaves novas, reassinando tudo e recadastrando o TPM.

E antes mesmo de começar, entre na configuração do firmware, coloque o Secure Boot em **Setup Mode** apagando as chaves existentes (a opção costuma se chamar *Clear Secure Boot Keys* ou *Reset to Setup Mode*) e inicie a ISO em modo UEFI, com o Secure Boot desativado. A ISO oficial não suporta Secure Boot; o cadastro das chaves acontece no fim da instalação, ainda no chroot.

Tendo isto em mente, podemos começar.

## Ambiente live

```bash
loadkeys us-acentos
setfont eurlatgr

cat /sys/firmware/efi/fw_platform_size # O resultado deve ser "64"

iwctl device list # Caso esteja usando conexão Wi-Fi, confira o nome da interface
iwctl station wlan0 connect "NOME_DA_REDE" # Troque wlan0 e NOME_DA_REDE pelos valores reais

ping -c 5 ping.archlinux.org

timedatectl set-ntp true
```

O perfil de Wi-Fi criado aqui, no iwd do ambiente live, não migra para o NetworkManager do sistema instalado: no primeiro boot, a senha da rede será pedida de novo.

## Pacman

```bash
vim /etc/pacman.conf
```

Edite as diferenças em relação ao arquivo que a ISO entrega, para não congelar padrões que evoluem com o pacote. As diferenças são estas:

- Descomente `Color`;
- Descomente `VerbosePkgLists`;
- Descomente `ParallelDownloads` e mude o valor para `10`;
- Descomente o repositório `[multilib]` e a linha `Include = /etc/pacman.d/mirrorlist` logo abaixo dele.

Como o `pacstrap` é chamado com `-P`, este `pacman.conf` é copiado para o sistema instalado.

## Mirrorlist

Depois, iremos configurar a lista de espelhos onde o Arch Linux baixará seus pacotes. Podemos editar de duas formas:

- [Ir para o modo automático](#mirrorlist-no-modo-automático)
- [Ir para o modo manual](#mirrorlist-no-modo-manual)

### Mirrorlist no modo automático

```bash
reflector --country "Brazil,United States" --protocol https --latest 20 --age 12 --sort rate --save /etc/pacman.d/mirrorlist
```

Os limites `--latest 20` e `--age 12` evitam testar mirrors demais e incluir mirrors desatualizados na lista. No sistema instalado, o pacote `reflector` entra junto e o `reflector.timer` refaz esta lista semanalmente com os mesmos critérios; quem escolher o modo manual não ativa esse timer, para a lista escrita à mão não ser sobrescrita.

### Mirrorlist no modo manual

```bash
vim /etc/pacman.d/mirrorlist
```

E no arquivo, deixamos da seguinte maneira:

```ini
##
## Arch Linux Mirrorlist
## Selected by @picancodev<https://github.com/picancodev>
##

Server = https://archlinux.c3sl.ufpr.br/$repo/os/$arch
Server = https://br.mirrors.cicku.me/archlinux/$repo/os/$arch
Server = https://mirror.ufscar.br/archlinux/$repo/os/$arch
Server = https://mirrors.ic.unicamp.br/archlinux/$repo/os/$arch
Server = https://fastly.mirror.pkgbuild.com/$repo/os/$arch
Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch
Server = https://ftpmirror.infania.net/mirror/archlinux/$repo/os/$arch
Server = https://mirror.rackspace.com/archlinux/$repo/os/$arch
```

## Particionamento e formatação

**Atenção:** os próximos passos apagam o disco inteiro. Faça backup do que precisar antes e confira, na saída do `lsblk -f`, que o disco escolhido não é a mídia de instalação.

```bash
lsblk -f
DISK=/dev/sdX
echo "$DISK" # Confira se é mesmo o disco que será apagado

sgdisk --zap-all $DISK # Caso precise, limpe o disco
```

A ESP tem 2 GiB, bem mais que o mínimo: além do systemd-boot, das UKIs principal e de fallback e, no dual-boot, do Windows Boot Manager, ela guarda cópias da UKI dos snapshots pinnados com `--keep-uki` no guia do Snapper, para o kernel bootar pareado com os módulos da raiz da época. Os tamanhos das partições são calculados em MiB inteiros de propósito: assim, a partição do LUKS nasce múltipla de 4096 bytes e aceita o `--sector-size 4096` sem problema.

O LUKS é aberto com `--allow-discards --persistent`, e a decisão é manter assim: sem essa flag, o dm-crypt bloqueia o TRIM e nem o discard assíncrono do Btrfs nem o `fstrim.timer` alcançam o SSD, o que cobra em desempenho de escrita conforme o disco enche. O custo é que quem ler o disco cru vê quais blocos estão livres e quais estão ocupados, o que pode revelar o sistema de arquivos e padrões de uso, mas não o conteúdo. Como não há objetivo de negação plausível aqui e o header do LUKS já fica visível no início da partição, o TRIM vale mais que esse vazamento; ele ainda ajuda a apagar headers antigos quando senhas ou slots forem revogados. A flag fica gravada no header pelo `--persistent` e pode ser mudada depois sem reinstalar, mas bloco já descartado não volta.

Antes de definir a senha do LUKS, atenção ao teclado: ela é digitada com o layout `us-acentos` carregado no ambiente live, e é esse mesmo layout que o `vconsole.conf` grava para o prompt de senha no boot. Teclas mortas mudam o que acentos e símbolos produzem, então teste os caracteres da senha antes, ou evite caracteres que dependam de tecla morta. A sequência digitada no boot precisa ser exatamente a mesma definida aqui. Essa senha é temporária: ela só existe até o guia do TPM 2.0 cadastrar o TPM e a chave de recuperação e apagar o slot de senha, no modelo do BitLocker. Temporária é a duração, não a força: ela protege o disco na janela entre a instalação e o fim daquele guia, então não use uma senha fraca pensando que ela logo some. Como ela é digitada poucas vezes, uma frase de quatro ou cinco palavras sem acento, ou uma senha gerada guardada no gerenciador só até o slot ser apagado, resolve sem custo prático.

Neste trecho, é importante levar em consideração se a instalação será para um computador onde só existirá o Linux (**single-boot**) ou se o disco será compartilhado com o Windows (**dual-boot**)

- [Ir para **single-boot**](#single-boot)
- [Ir para **dual-boot**](#dual-boot)

### Single-boot

```bash
ROOT_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 - 2048 - 2 ))

sgdisk -o \
        -n1:0:+2G -t1:EF00 \
        -n2:0:+"${ROOT_MIB}"M -t2:8309 \
        -p "$DISK"

BOOT="${DISK}1"
ROOT="${DISK}2"

wipefs -a "$BOOT" "$ROOT" # Limpa assinaturas antigas das partições novas

LUKS_NAME="cryptroot"

cryptsetup -q luksFormat --sector-size 4096 "$ROOT"
cryptsetup -q open --allow-discards --persistent "$ROOT" "$LUKS_NAME"

LUKS_DEVICE="/dev/mapper/${LUKS_NAME}"
LUKS_UUID=$(cryptsetup luksUUID "$ROOT") # Será importante mais tarde

mkfs.fat -F 32 "$BOOT"
mkfs.btrfs "$LUKS_DEVICE"
```

### Dual-boot

```bash
DISK_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 ))
HALF_MIB=$(( (DISK_MIB - 3072 - 16 - 2) / 2 ))

sgdisk -o \
        -n1:0:+2G -t1:EF00 \
        -n2:0:+"${HALF_MIB}"M -t2:8309 \
        -n3:0:+16M -t3:0C01 \
        -n4:0:+"${HALF_MIB}"M -t4:0700 \
        -n5:0:+1G -t5:2700 \
        -A 5:set:0 \
        -A 5:set:63 \
        -p "$DISK"

BOOT="${DISK}1"
ROOT="${DISK}2"
WINDOWS="${DISK}4"
RECOVERY="${DISK}5"

wipefs -a "$BOOT" "$ROOT" "$WINDOWS" "$RECOVERY" # Limpa assinaturas antigas das partições novas

LUKS_NAME="cryptroot"

cryptsetup -q luksFormat --sector-size 4096 "$ROOT"
cryptsetup -q open --allow-discards --persistent "$ROOT" "$LUKS_NAME"

LUKS_DEVICE="/dev/mapper/${LUKS_NAME}"
LUKS_UUID=$(cryptsetup luksUUID "$ROOT") # Será importante mais tarde

mkfs.fat -F 32 "$BOOT"
mkfs.btrfs "$LUKS_DEVICE"
mkfs.ntfs -f "${WINDOWS}"
mkfs.ntfs -f "${RECOVERY}"
```

## Btrfs e montagem de partições

Os subvolumes abaixo separam o que entra nos snapshots do sistema (`@`) do que fica fora deles: `/home`, cache, logs, Flatpak, machines e portables não voltam num rollback. O `@.snapshots` é montado em `/.snapshots`, no layout que o Snapper espera, e recebe permissão `750` mais abaixo.

```bash
mount "$LUKS_DEVICE" /mnt

SUBVOLUMES=(
    @:
    @home:/home
    @cache:/var/cache/
    @flatpak:/var/lib/flatpak
    @machines:/var/lib/machines
    @portables:/var/lib/portables
    @log:/var/log
    @.snapshots:/.snapshots
)

for ITEM in "${SUBVOLUMES[@]}"; do
    btrfs subvolume create "/mnt/${ITEM%%:*}"
done

umount /mnt # Importante desmontar, pois iremos remontar no mesmo ponto com os subvolumes

OPTIONS="noatime,compress=zstd:5" # Definimos as opções dos subvolumes Btrfs

for ITEM in "${SUBVOLUMES[@]}"; do
  mount -m -o "$OPTIONS",subvol="${ITEM%%:*}" "$LUKS_DEVICE" "/mnt${ITEM#*:}"
done

chmod 750 /mnt/.snapshots # Permissão que o Snapper espera para o diretório de snapshots

mount -m -o umask=0077 "$BOOT" "/mnt/boot"
```

## Preparação do sistema

```bash
mkdir -p /mnt/etc/mkinitcpio.conf.d
mkdir -p /mnt/etc/mkinitcpio.d
mkdir -p /mnt/etc/cmdline.d
mkdir -p /mnt/boot/EFI/Linux/arch
```

### Console

```bash
vim /mnt/etc/vconsole.conf
```

Adicione:

```ini
KEYMAP=us-acentos
FONT=eurlatgr
```

### mkinitcpio

```bash
vim /mnt/etc/mkinitcpio.conf.d/99-hooks.conf
```

E escreva, tomando atenção redobrada ao conteúdo:

```ini
HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)
```

Depois, o `preset` do Kernel Linux que será instalado logo mais.

```bash
vim /mnt/etc/mkinitcpio.d/linux.preset
```

E no seu conteúdo:

```ini
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default' 'fallback')

default_uki="/boot/EFI/Linux/arch/default.efi"

fallback_uki="/boot/EFI/Linux/arch/fallback.efi"
fallback_options="-S autodetect"
```

E, por fim, o **cmdline** que será usado pelo mkinitcpio.

```bash
echo -e "rd.luks.name=$LUKS_UUID=$LUKS_NAME root=$LUKS_DEVICE rootflags=subvol=@ rw" > /mnt/etc/cmdline.d/00-root.conf
```

## Instalação do sistema

Troque `amd-ucode` por `intel-ucode`, caso seu processador seja Intel. No dual-boot, acrescente `efibootmgr` e `ntfsprogs` à lista: o primeiro para mexer na ordem de boot depois que o Windows for instalado, o segundo pelas ferramentas de formatação e manutenção NTFS (`mkfs.ntfs`, `ntfsfix`). O driver NTFS em si já vem no kernel, então o `ntfs-3g` não é necessário para montar a partição do Windows.

```bash
pacstrap -KP /mnt base linux linux-firmware sudo systemd-ukify sbctl networkmanager cryptsetup btrfs-progs dosfstools reflector man-db man-pages amd-ucode vim nano
```

### Fstab

Precisamos editar o conteúdo gerado pelo comando `genfstab` para afinar as opções do Btrfs e minificar as opções da ESP. Edite só o campo de opções de cada linha, mantendo os UUIDs gerados e um espaço entre os campos; não realinhe o arquivo em colunas.

```bash
genfstab -U /mnt > /mnt/etc/fstab
vim /mnt/etc/fstab
```

No conteúdo, o arquivo deve ficar mais ou menos como o exemplo a seguir (`00000000-0000-0000-0000-000000000000` e `0000-0000` são apenas exemplos - mantenha os valores que estiverem escritos nestes trechos):

```ini
# <file system> <dir> <type> <options> <dump> <pass>
UUID=00000000-0000-0000-0000-000000000000 / btrfs noatime,compress=zstd:5,subvol=@ 0 0
UUID=00000000-0000-0000-0000-000000000000 /home btrfs noatime,compress=zstd:5,subvol=@home 0 0
UUID=00000000-0000-0000-0000-000000000000 /var/cache btrfs noatime,compress=zstd:5,subvol=@cache 0 0
UUID=00000000-0000-0000-0000-000000000000 /var/lib/flatpak btrfs noatime,compress=zstd:5,subvol=@flatpak 0 0
UUID=00000000-0000-0000-0000-000000000000 /var/lib/machines btrfs noatime,compress=zstd:5,subvol=@machines 0 0
UUID=00000000-0000-0000-0000-000000000000 /var/lib/portables btrfs noatime,compress=zstd:5,subvol=@portables 0 0
UUID=00000000-0000-0000-0000-000000000000 /var/log btrfs noatime,compress=zstd:5,subvol=@log 0 0
UUID=00000000-0000-0000-0000-000000000000 /.snapshots btrfs noatime,compress=zstd:5,subvol=@.snapshots 0 0
UUID=0000-0000 /boot vfat umask=0077 0 2
```

## Chroot

```bash
arch-chroot -S /mnt
```

### Timezone

```bash
ln -sf /usr/share/zoneinfo/America/Sao_Paulo /etc/localtime
hwclock --systohc
```

> O `hwclock --systohc` grava o relógio de hardware (RTC) em UTC, que é a convenção do Linux.
> No dual-boot, o Windows precisa ser ajustado para a mesma convenção, senão o relógio dele aparece deslocado em relação ao fuso a cada troca de sistema. Depois de instalar o Windows, rode o comando abaixo num terminal como administrador e reinicie o Windows:
> `reg add "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /t REG_DWORD /d 1 /f`
> No single-boot, esse ajuste no Windows não se aplica.

### Idioma

```bash
vim /etc/locale.gen
```

E no documento, descomente as seguintes linhas ou apague tudo e deixe apenas:

```ini
pt_BR.UTF-8 UTF-8
en_US.UTF-8 UTF-8
```

E continuamos com:

```bash
locale-gen
echo "LANG=pt_BR.UTF-8" > /etc/locale.conf
```

### Hostname

```bash
echo "nome-do-computador" > /etc/hostname
```

#### Hosts

```bash
vim /etc/hosts
```

O documento deve ficar assim:

```ini
# IPv4
127.0.0.1  localhost
127.0.1.1  nome-do-computador.localdomain nome-do-computador

# IPv6
::1        localhost ip6-localhost ip6-loopback
ff02::1    ip6-allnodes
ff02::2    ip6-allrouters
```

#### Rede

```bash
mkdir -p /etc/NetworkManager/conf.d
vim /etc/NetworkManager/conf.d/dns.conf
```

No arquivo, adicione:

```ini
[main]
dns=systemd-resolved
```

Depois, rode:

```bash
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
```

Se você não configurou o mirrorlist automático, [pule para a seção seguinte](#usuário).

#### Reflector

Esta parte é só para quem usou o [modo automático](#mirrorlist-no-modo-automático) de mirrorlist. Edite a configuração do Reflector com os mesmos critérios usados no ambiente live:

```bash
vim /etc/xdg/reflector/reflector.conf
```

E deixe o arquivo assim:

```ini
--save /etc/pacman.d/mirrorlist
--protocol https
--country "Brazil,United States"
--latest 20
--age 12
--sort rate
```

O timer que roda esta configuração semanalmente é ativado na seção de serviços. Quem usou o modo manual pula esta parte e não ativa o timer, para a mirrorlist escrita à mão não ser sobrescrita.

### Usuário

Troque "Nome Completo" pelo seu nome e "usuario" pelo nome de usuário que será usado pela sua conta (este nome também vai ser a terminação do seu diretório em `/home`)

```bash
useradd -m -G wheel -c "Nome Completo" usuario
passwd usuario
```

### Desativar root e configurar sudo

```bash
echo "%wheel ALL=(ALL:ALL) ALL" | EDITOR=tee visudo /etc/sudoers.d/00-wheel
chmod 0440 /etc/sudoers.d/00-wheel
```

Depois, crie as pastas e os arquivos para emergência e recuperação do systemd.

```bash
mkdir -p /etc/systemd/system/emergency.service.d
mkdir -p /etc/systemd/system/rescue.service.d
```

Crie o `override.conf` para emergências:

```bash
vim /etc/systemd/system/emergency.service.d/override.conf
```

E no arquivo:

```ini
[Service]
Environment=SYSTEMD_SULOGIN_FORCE=1
```

E crie também o `override.conf` para recuperação:

```bash
vim /etc/systemd/system/rescue.service.d/override.conf
```

E no arquivo (o conteúdo é o mesmo do override da emergência):

```ini
[Service]
Environment=SYSTEMD_SULOGIN_FORCE=1
```

Enfim, podemos bloquear o acesso de `root`:

```bash
passwd -l root
```

### Bootloader e Secure Boot

Antes de instalar o bootloader, criamos as chaves do Secure Boot e a chave de assinatura de PCR que o guia do TPM 2.0 vai usar. Confira antes se o firmware está mesmo em Setup Mode:

```bash
sbctl status
sbctl create-keys
ukify genkey \
    --pcr-private-key=/etc/systemd/tpm2-pcr-private-key-initrd.pem \
    --pcr-public-key=/etc/systemd/tpm2-pcr-public-key-initrd.pem
chmod 600 /etc/systemd/tpm2-pcr-private-key-initrd.pem
mkdir -p /etc/kernel
vim /etc/kernel/uki.conf
```

E no arquivo:

```ini
[UKI]
SignInitrdPCRs=yes

[PCRSignature:initrd]
Phases=enter-initrd
PCRPrivateKey=/etc/systemd/tpm2-pcr-private-key-initrd.pem
PCRPublicKey=/etc/systemd/tpm2-pcr-public-key-initrd.pem
```

A chave de PCR faz o `ukify` assinar a política de PCR 11 dentro de cada UKI, para o desbloqueio pelo TPM sobreviver às atualizações de kernel. Quem assina a UKI para o Secure Boot é o `sbctl`; o `ukify` só assina a política de PCR. Reconstrua as UKIs já com a assinatura de PCR e assine a cópia do `systemd-boot` que o `bootctl` usa, gerando o arquivo `.signed`:

```bash
mkinitcpio -P
sbctl sign -s \
    -o /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed \
    /usr/lib/systemd/boot/efi/systemd-bootx64.efi
bootctl install
```

Depois, criamos as entradas do sistema.

```bash
vim /boot/loader/entries/arch.conf
```

Adicione:

```ini
title    Arch Linux
sort-key arch-00
uki      /EFI/Linux/arch/default.efi
```

E depois:

```bash
vim /boot/loader/entries/arch-fallback.conf
```

Com o conteúdo:

```ini
title    Arch Linux
version  Fallback
sort-key arch-01
uki      /EFI/Linux/arch/fallback.efi
```

E configuramos os parâmetros gerais do systemd-boot, em seguida.

```bash
vim /boot/loader/loader.conf
```

Com o conteúdo:

```ini
default arch.conf
timeout 5
console-mode auto
editor no
```

O `editor no`, junto com a cmdline embutida na UKI, impede acrescentar parâmetros de depuração pelo menu de boot. É uma escolha de segurança: a recuperação passa pelos modos de emergência e recuperação do systemd e pela mídia de instalação, não pela edição de parâmetros no boot.

Agora assinamos o resto do caminho de boot, registrando tudo para o hook do pacman reassinar nas atualizações, e conferimos antes de cadastrar qualquer chave:

```bash
sbctl sign -s \
    /boot/EFI/BOOT/BOOTX64.EFI \
    /boot/EFI/systemd/systemd-boot-fallbackx64.efi \
    /boot/EFI/Linux/arch/default.efi \
    /boot/EFI/Linux/arch/fallback.efi \
    /boot/vmlinuz-linux
sbctl verify
```

O `vmlinuz-linux` solto na ESP não está no caminho de boot, mas assinar e registrar mantém o `sbctl verify` limpo. Se o arquivo de fallback do `systemd-boot` não existir, tire-o da lista e rode de novo.

Com tudo assinado e conferido, cadastramos as chaves próprias junto com as da Microsoft. O `-i` ignora o atributo imutável das variáveis EFI, que alguns firmwares mantêm mesmo em Setup Mode:

```bash
sbctl enroll-keys -i -m
sbctl sign-all
sbctl verify
sbctl status
```

Se o cadastro falhar aqui, não há dano: o firmware continua em Setup Mode com o Secure Boot desativado, o sistema boota normalmente e o cadastro pode ser terminado depois do primeiro login, com os mesmos comandos.

### Serviços essenciais do systemd

```bash
systemctl enable btrfs-scrub@-.timer \
                 fstrim.timer \
                 systemd-timesyncd.service \
                 NetworkManager.service \
                 reflector.timer \ # Somente se tiver usado o mirrorlist automático
                 systemd-resolved.service \
                 systemd-boot-update.service
```

O `fstrim.timer` cuida do TRIM periódico da ESP e das partições NTFS; o Btrfs já faz discard assíncrono por padrão.

## Finalização

```bash
exit
umount -R /mnt
cryptsetup close "$LUKS_NAME"
reboot
```

Retire a mídia de instalação ao reiniciar. Em muitos firmwares, o Secure Boot já volta ativado depois do cadastro; se o primeiro boot recusar o bootloader ou cair na configuração do firmware, ative o Secure Boot nela e inicie o Arch. O primeiro boot pede a senha do LUKS e cai no login, já com o Secure Boot ativo. Confira o estado final:

```bash
bootctl status
sbctl status
```

O esperado é `Secure Boot: enabled (user)` no `bootctl status` e, no `sbctl status`, Setup Mode desativado, Secure Boot ativado e chaves da Microsoft presentes.

Próximo guia: [TPM 2.0 para desbloqueio do LUKS](./tpm-2.0.md)
