# Guia do TPM 2.0 para desbloqueio do LUKS

Este guia abaixo assume que o Arch Linux foi instalado usando o [guia de instalação](./instalacao-arch.md) presente neste site.

Antes de começar, confira que o Secure Boot está ativo e que o TPM aparece:

```bash
bootctl status
sudo sbctl verify
systemd-cryptenroll --tpm2-device=list
```

Defina o disco. A partição do LUKS é a segunda, como no guia de instalação:

```bash
DISK=/dev/sdX
ROOT="${DISK}2"
echo "$ROOT"
```

## Cadastro do TPM

Cadastre o TPM no volume. O comando pede a senha atual do LUKS, criada na instalação: ela é a credencial inicial que autoriza cadastrar os outros slots e será apagada no fim deste guia.

```bash
sudo systemd-cryptenroll \
    --wipe-slot=tpm2 \
    --tpm2-device=auto \
    --tpm2-pcrs=7 \
    --tpm2-public-key=/etc/systemd/tpm2-pcr-public-key-initrd.pem \
    --tpm2-public-key-pcrs=11 \
    --tpm2-public-key-policyref=initrd \
    --tpm2-with-pin=no \
    "$ROOT"
```

O `--wipe-slot=tpm2` apaga um cadastro anterior de TPM, então o mesmo comando serve para reparar o slot depois de uma mudança de firmware, de chaves do Secure Boot ou do Windows. Num reparo, quem autoriza é a chave de recuperação.

Confira os slots do volume. O esperado, neste ponto, é senha e TPM:

```bash
sudo systemd-cryptenroll "$ROOT"
```

## Chave de recuperação

Com o TPM cadastrado, crie a chave de recuperação do LUKS:

```bash
sudo systemd-cryptenroll --recovery-key "$ROOT"
```

O comando mostra a chave uma única vez. Guarde-a fora do PC, em papel ou gerenciador de senhas. Ela é a única reserva: destrava o disco quando o TPM recusar, por exemplo depois de uma atualização de firmware, como a chave de recuperação do BitLocker.

## Teste

Reinicie. O sistema deve passar direto pelo desbloqueio do disco, sem pedir a senha do LUKS, e parar na tela de login.

Se pedir a senha, destrave com ela normalmente, confira já logado se o Secure Boot continua ativo e se o `sbctl verify` está limpo, e não apague o slot de senha ainda. Mudança de firmware, de chaves do Secure Boot, instalação do Windows depois do cadastro ou limpeza do TPM mudam o estado medido e fazem o TPM recusar; nesses casos, rode o cadastro de novo, com o sistema já no estado final, e repita o teste.

## Remoção da senha do LUKS

O reboot do teste encerrou o shell anterior, então defina o disco de novo:

```bash
DISK=/dev/sdX
ROOT="${DISK}2"
echo "$ROOT"
```

Com o teste aprovado e a chave de recuperação guardada fora do PC, apague o slot de senha:

```bash
sudo systemd-cryptenroll --wipe-slot=password "$ROOT"
```

Confira os slots do volume. O esperado agora é só TPM e chave de recuperação:

```bash
sudo systemd-cryptenroll "$ROOT"
```

Daqui em diante não existe mais senha do LUKS: no dia a dia quem destrava é o TPM, e quando ele recusar, quem destrava é a chave de recuperação. Perder a chave e o TPM ao mesmo tempo é perder o disco. A senha de login do usuário continua existindo normalmente.

## Backup do header do LUKS

Por fim, com os slots já no estado final, guarde um backup do header:

```bash
sudo cryptsetup luksHeaderBackup "$ROOT" --header-backup-file /root/luks-header-backup.img
sudo chmod 600 /root/luks-header-backup.img
```

Copie `/root/luks-header-backup.img` para fora do PC. Refaça o backup a cada mudança de slot e destrua o anterior: restaurar um header antigo reativa as senhas e chaves da época dele. Atenção: o backup do header junto com a chave de recuperação destrava o disco. Trate o arquivo como uma cópia da chave, não como um arquivo qualquer.

Próximo guia: [NVIDIA](./guia-nvidia.md)
