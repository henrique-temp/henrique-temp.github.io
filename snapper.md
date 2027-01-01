# Guia do Snapper e do primeiro snapshot

Este guia parte do sistema instalado pelo [passo a passo de instalação](./instalacao-arch.md), com Secure Boot ativo, o [TPM 2.0](./tpm-2.0.md) configurado e ainda poucos pacotes. O objetivo é guardar esse ponto como o primeiro snapshot e, daqui para frente, fotografar o sistema em volta de cada transação do pacman e periodicamente pela linha do tempo.

Algumas decisões deste guia:

1. Os snapshots cobrem só o subvolume raiz `@`. `@home`, `@cache`, `@log`, `@flatpak`, `@machines` e `@portables` ficam fora, como o layout do guia de instalação já separou;
2. A ESP fica fora do Btrfs, então as UKIs em `/boot` não fazem parte de snapshot nenhum - e isto é por design;
3. O `snap-pac` cria um par de snapshots, antes e depois, em volta de cada transação do pacman;
4. As entradas de snapshot no menu de boot vêm do `snapshot-entries`, programa próprio criado por [@picancodev](https://github.com/picancodev) com apoio de IA: cada snapshot ganha uma entrada no systemd-boot bootando a mesma UKI, com um addon de cmdline assinado carregando o `rootflags` dele;
5. Snapshot não é backup. Ele mora no mesmo disco e no mesmo LUKS; protege contra atualização ruim e erro de configuração, não contra perda do disco.

Como o Snapper entra só agora, as transações da instalação e do TPM não foram fotografadas. O primeiro snapshot é o marco: sistema instalado, Secure Boot e TPM prontos, antes do driver de vídeo e qualquer outro pacote.

## Instalação

```bash
sudo pacman -S --needed snapper snap-pac
```

## Configuração

O guia de instalação já montou o subvolume `@.snapshots` em `/.snapshots`, e o Snapper recusa criar a configuração sobre uma montagem existente. Então desmonte, deixe o Snapper criar a configuração, apague o subvolume `.snapshots` que ele criou dentro da raiz e monte o `@.snapshots` de volta pelo `fstab`:

```bash
sudo umount /.snapshots
sudo rm -r /.snapshots
sudo snapper -c root create-config /
sudo btrfs subvolume delete /.snapshots
sudo mkdir /.snapshots
sudo mount -a
sudo chmod 750 /.snapshots
```

Confira que a configuração existe e que `/.snapshots` está montado:

```bash
sudo snapper list-configs
findmnt /.snapshots
```

Os limites de retenção ficam em `/etc/snapper/configs/root`, nas variáveis `NUMBER_LIMIT` e `TIMELINE_LIMIT_*`. Os padrões do Snapper servem para começar; ajuste depois de ver quanto espaço os snapshots ocupam de verdade, com `sudo btrfs filesystem du -s /.snapshots/*`.

## Entradas de boot com o snapshot-entries

Baixe o programa deste site e instale na raiz do sistema. Ele traz o executável, a manpage e as units do systemd:

```bash
curl -LO https://henrique-temp.github.io/snapshot-entries-0.7.0.tar.gz
sudo tar -xzf snapshot-entries-0.7.0.tar.gz -C / --strip-components=1
```

O padrão do programa aponta para uma UKI em `/EFI/arch/default.efi`, mas neste sistema ela fica em `/EFI/Linux/arch/default.efi`. Copie o exemplo de configuração e corrija o caminho:

```bash
sudo cp /usr/local/share/doc/snapshot-entries/snapshot-entries.conf.example /etc/snapshot-entries.conf
sudo vim /etc/snapshot-entries.conf
```

Na linha `UKI=`, deixe:

```ini
UKI=/EFI/Linux/arch/default.efi
```

Ative a unit que vigia `/.snapshots` e sincroniza as entradas a cada snapshot criado ou apagado:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now snapshot-entries.path
```

## Primeiro snapshot

Crie o snapshot do marco e pinne ele sem entrada no menu, guardando uma cópia da UKI atual na ESP: ele fica guardado para sempre, fora da limpeza automática, não ocupa o menu de boot no dia a dia e, quando a entrada for colocada, boota com o kernel da época, pareado com os módulos da raiz dele. É para caber cópias como essa que a ESP do guia de instalação tem 2 GiB.

```bash
sudo snapper -c root create --description "Base limpa - Secure boot e TPM configurados"
sudo snapshot-entries pin 1 --no-entry --keep-uki "Base limpa - Secure boot e TPM configurados"
sudo snapper -c root list
```

Se um dia for preciso bootar por ele, coloque a entrada no menu e reinicie. Para tirar a entrada de volta, sem soltar o pin:

```bash
sudo snapshot-entries show 1
sudo snapshot-entries hide 1
```

## Linha do tempo e limpeza

Ative os timers de snapshots periódicos e de limpeza por idade:

```bash
sudo systemctl enable --now snapper-timeline.timer
sudo systemctl enable --now snapper-cleanup.timer
```

Daqui para frente, cada transação do pacman ganha um par antes/depois pelo `snap-pac`, e a linha do tempo guarda snapshots periódicos, limpos pelos limites da configuração.

## Limites

As entradas dos snapshots comuns bootam a UKI atual, com o kernel atual: um snapshot anterior a uma atualização de kernel pode subir sem os módulos correspondentes. Só o snapshot pinnado com `--keep-uki`, como o primeiro, guarda a UKI da época e boota pareado. As entradas servem para desfazer mudanças de pacotes e de configuração; voltar o kernel junto é privilégio do pin com cópia. Voltar de vez a um snapshot, promovendo o subvolume, ainda não está coberto aqui: o boot pelo menu é o retorno de um boot só, e o `snapper undochange` desfaz a transação com o sistema iniciado normalmente.

Próximo guia: [NVIDIA](./nvidia.md)
