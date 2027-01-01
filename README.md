# Instalação e configuração do Arch Linux

Este site contém os guias de instalação e de TPM 2.0 abaixo, e conterá guias de instalação e configuração de drivers da **NVIDIA**, instalação de pacotes-base para receber um ambiente de desktop e diferentes caminhos para o desktop em si.

Os guias aqui contidos são **extremamente opinativos** - tendo sido feitos com base nas [minhas](https://github.com/henrique-temp) necessidades.

## 🐧 Guias

- [Passo a passo de instalação do Arch](./instalacao-arch.md) - Instalação manual em disco SATA, em single-boot ou dual-boot com o Windows instalado depois: LUKS2, Btrfs com subvolumes, UKIs com systemd-boot, Secure Boot com chaves próprias junto das da Microsoft e base mínima com NetworkManager, sem desktop.
- [TPM 2.0 para desbloqueio do LUKS](./tpm-2.0.md) - Desbloqueio automático do disco pelo TPM 2.0, sem PIN, no modelo do BitLocker: chave de recuperação como única reserva, remoção da senha temporária do LUKS e backup do header.

## ⚖️ Licença

Os textos deste site estão disponíveis sob a licença [GNU - General Public License 2.0 or later](./LICENSE)
