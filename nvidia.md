# Guia da NVIDIA

Este guia parte do sistema instalado pelo [guia de instalação](./instalacao-arch.md), com Secure Boot ativo, o [TPM 2.0](./tpm-2.0.md) e o [Snapper](./snapper.md) configurados.

Algumas decisões deste guia:

1. O pacote é o `nvidia-open` pré-compilado, que casa com o kernel `linux` padrão, o único kernel deste sistema. Um segundo kernel exigiria a variante DKMS, que não entra aqui;
2. O Snapper veio antes de propósito: a instalação do driver é a primeira transação grande fotografada pelo `snap-pac`, e o snapshot anterior a ela é o ponto de retorno se o boot gráfico quebrar;
3. O kernel do Arch não força assinatura de módulos, então o módulo pré-compilado carrega com o Secure Boot ativo sem chave de módulo separada. Quem é assinado é a UKI, refeita com os módulos dentro e reassinada pelo `sbctl` no fim deste guia.

## Modeset

Ligue o modeset do driver DRM da NVIDIA, que os compositores Wayland esperam:

```bash
echo "options nvidia_drm modeset=1 fbdev=1" | sudo tee /etc/modprobe.d/nvidia.conf
```

## KMS antecipado

Coloque os módulos no initramfs, para o console e o compositor já subirem no driver da NVIDIA, e não no framebuffer do firmware:

```bash
echo "MODULES=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)" | sudo tee /etc/mkinitcpio.conf.d/nvidia.conf
```

As duas configurações vêm antes dos pacotes de propósito: instalar o driver já dispara o hook do `mkinitcpio`, que reconstrói as UKIs — com as configurações no lugar, elas já nascem com os módulos dentro, sem rodar o `mkinitcpio` uma segunda vez.

## Pacotes

```bash
sudo pacman -S --needed nvidia-open nvidia-utils lib32-nvidia-utils egl-wayland2
```

## Assinatura

O hook do `sbctl` já assina as UKIs reconstruídas na instalação. Confira:

```bash
sudo sbctl verify
```

## Suspensão e retomada

Ative os serviços que preservam a memória de vídeo na suspensão, na hibernação e na retomada:

```bash
sudo systemctl enable nvidia-suspend.service nvidia-hibernate.service nvidia-resume.service
```

## Conferência

Reinicie. Depois, confira se o driver carregou:

```bash
lsmod | grep nvidia
nvidia-smi
```

O `nvidia-smi` deve listar a sua GPU com a versão do driver.

Próximo guia: [Desktop-base](./desktop-base.md)
