# Instalação e configuração do Arch Linux

Este site contém os guias abaixo, do passo a passo de instalação ao desktop-base, e conterá diferentes caminhos para o desktop em si.

Os guias aqui contidos são **extremamente opinativos** - tendo sido feitos com base nas [minhas](https://github.com/henrique-temp) necessidades.

## 🐧 Guias

- [Passo a passo de instalação do Arch](./instalacao-arch.md) - Instalação manual em disco SATA, em single-boot ou dual-boot com o Windows instalado depois: LUKS2, Btrfs com subvolumes, UKIs com systemd-boot, Secure Boot com chaves próprias junto das da Microsoft e base mínima com NetworkManager, sem desktop.
- [TPM 2.0 para desbloqueio do LUKS](./tpm-2.0.md) - Desbloqueio automático do disco pelo TPM 2.0, sem PIN, no modelo do BitLocker: chave de recuperação como única reserva, remoção da senha temporária do LUKS e backup do header.
- [Snapper e o primeiro snapshot](./snapper.md) - Snapshots do subvolume raiz com o Snapper e o `snap-pac` em volta de cada transação do pacman, entradas de snapshot no menu de boot com o `snapshot-entries` e o primeiro snapshot pinnado como marco do sistema limpo.
- [NVIDIA](./nvidia.md) - Driver `nvidia-open` pré-compilado para a GTX 1660, modeset, módulos no initramfs para o KMS antecipado, UKIs refeitas e reassinadas para o Secure Boot e serviços de suspensão e retomada.
- [Desktop-base](./desktop-base.md) - Substrato para receber um desktop: pacotes numa transação só, firewall, áudio e Bluetooth, fontes, Flatpak, memória com zram e `systemd-oomd` e AUR com paru compilando em chroot limpo.

## ⚖️ Licença

Os textos deste site estão disponíveis sob a licença [GNU - General Public License 2.0 or later](./LICENSE)
