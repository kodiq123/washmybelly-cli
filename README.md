# WashMyBelly CLI

Manutenção do Windows pela linha de comando: um port em PowerShell do módulo **Wash My Belly** do
[OmniGet](https://github.com/tonhowtf/omniget).

**Não precisa instalar nada.** O programa roda com o PowerShell 5.1, que já vem no Windows 10 e no 11.
Para levar para outro PC, copie a pasta inteira (pendrive, rede ou zip) e abra o `WashMyBelly.cmd`.

### Rodar direto pelo PowerShell (sem baixar nada à mão)

```powershell
irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1 | iex
```

Para passar argumentos (por exemplo, o modo simulação):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1))) -DryRun
```

O `get.ps1` não deixa rastro: baixa a versão mais recente do GitHub para uma pasta temporária
(`%TEMP%\WashMyBelly-<id>`), e um processo oculto apaga essa pasta inteira (programa, histórico,
logs e backups) alguns segundos depois que o WashMyBelly fecha — inclusive se a janela for fechada
no X ou se ele tiver sido reaberto como administrador. Por isso, nesse modo, o **Histórico /
desfazer** e a **quarentena** só valem enquanto a janela estiver aberta. As mudanças aplicadas no
Windows continuam. Para ter administrador, abra o PowerShell como administrador antes de rodar o
comando (ou use "Reabrir como administrador" no menu).

### Versão de arquivo único

Para levar só um arquivo, gere o `dist\WashMyBelly.cmd`:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-single.ps1
```

Esse `.cmd` (~1,3 MB) já leva o `wmb.ps1`, a `lib\` e a `data\` dentro dele. Copie-o para qualquer
lugar e abra. Na primeira execução ele extrai os arquivos para
`%LOCALAPPDATA%\WashMyBelly\app\<versão>` e, nas próximas, roda direto de lá. Ao abrir uma versão
nova, as versões antigas extraídas são apagadas.

## Créditos

O **Wash My Belly** é criação do [OmniGet](https://github.com/tonhowtf/omniget), de
[tonhowtf](https://github.com/tonhowtf). O OmniGet é um app gratuito e de código aberto (GPL-3.0)
para baixar mídia e cuidar do PC. O desenho, as regras, os catálogos e a lógica de segurança deste
projeto vêm do módulo `omniget-core/src/core/washmybelly`. Este repositório só leva esse trabalho
para uma interface de linha de comando em PowerShell.

Se você usa e gosta, dê uma estrela e apoie o projeto original: <https://github.com/tonhowtf/omniget>.

Este port não é oficial nem tem ligação com o OmniGet. Problemas encontrados aqui devem ser
reportados neste repositório, não no do OmniGet.

O OmniGet, por sua vez, se apoia em vários projetos abertos, cujos dados este port também usa:

| Projeto | Usado para |
|---|---|
| [privacy.sexy](https://github.com/undergroundwires/privacy.sexy) | Scripts de privacidade |
| [BleachBit](https://github.com/bleachbit/bleachbit) e [Kudu](https://github.com/AdventDevInc/kudu) | Regras de limpeza |
| [Bulk Crap Uninstaller](https://github.com/Klocman/Bulk-Crap-Uninstaller) | Desenho do desinstalador |
| [Win11Debloat](https://github.com/Raphire/Win11Debloat), [WinUtil](https://github.com/ChrisTitusTech/winutil) e [Sophia Script](https://github.com/farag2/Sophia-Script-for-Windows) | Catálogos de apps e ajustes |
| [WindowsSpyBlocker](https://github.com/crazy-max/WindowsSpyBlocker) | Lista de bloqueio do hosts |
| [Mole](https://github.com/tw93/Mole) | Lista de proteção |
| [kondo](https://github.com/tbillington/kondo) | Artefatos de projetos |
| [PresentMon](https://github.com/GameTechDev/PresentMon) | Medição de FPS |

## Como usar

| Comando | O que faz |
|---|---|
| `WashMyBelly.cmd` | Abre o menu. |
| `WashMyBelly.cmd -DryRun` | Modo simulação: mostra tudo o que faria, mas não altera nada. |
| `WashMyBelly.cmd apps` | Abre um módulo direto. Os outros módulos: `clean`, `startup`, `tweaks`, `privacy`, `hosts`, `disk`, `power`, `monitor`, `security`, `packages`, `maintenance`, `game`, `perf`, `history` e `info`. |
| `WashMyBelly.cmd -Help` | Mostra a ajuda. |
| `WashMyBelly.cmd -Lang en` | Abre em inglês (`pt` para português). |

### Idioma

O programa fala **português** e **inglês**. Na primeira vez ele usa o idioma do Windows (português
se o Windows estiver em português, inglês nos outros casos). Para trocar, use **Idioma / Language**
no menu principal; a escolha fica salva. Com o `irm ... | iex` nada fica salvo, então vale o idioma
do Windows ou o `-Lang`.

Os catálogos vêm em inglês dos projetos de origem e, em português, são traduzidos pelos arquivos
`lang/pt*.json`: ajustes (Win11Debloat, WinUtil, Sophia) e apps da Store em `lang/pt.json`, scripts
do privacy.sexy em `lang/pt.privacy.json` e regras de limpeza do BleachBit/Kudu em
`lang/pt.clean.json`. Ficam no original só os nomes de programas e marcas, os links das
referências e as respostas do próprio Windows (nomes de planos de energia, saída do `sfc`,
`winget` etc.).

Para traduzir para outro idioma, crie `lang/<código>.json` no mesmo formato do `lang/en.json`
(chave = texto em português do código, valor = tradução, `{0}`/`{1}` = valores preenchidos na hora)
e rode `powershell -File tools\i18n-extract.ps1 -Lang <código>` para listar o que falta.

Várias ações precisam de administrador, como desinstalar programas instalados para todos os
usuários, mexer em `HKLM`, alterar o arquivo hosts, rodar o SFC/DISM e aplicar os scripts de
privacidade. Para isso, use **"Reabrir como administrador"** no menu ou clique com o botão direito
no `WashMyBelly.cmd` e escolha **"Executar como administrador"**.

### Como usar as listas

- Digite números para marcar ou desmarcar itens: `3`, `1,4,7` ou `2-9`.
- `a` marca todos os itens visíveis e `x` limpa a seleção.
- `/texto` filtra a lista, e `/` sozinho limpa o filtro.
- `n` e `p` mudam de página.
- `ok` (ou Enter) confirma; `0` volta.

## Módulos

| Módulo | O que faz |
|---|---|
| **Apps** | Desinstala programas. Junta registro, MSI, winget, Microsoft Store, Steam, Scoop e pastas órfãs em `Program Files`. Usa o modo silencioso de cada instalador (MSI, Inno, NSIS, winget). Depois procura restos (pastas, registro, atalhos, serviços, tarefas), cada um com uma nota de confiança. Também remove bloatware da Store pelos catálogos Win11Debloat, Sophia e WinUtil. |
| **Limpeza** | Cerca de 480 regras (OmniGet, Kudu e BleachBit) para temporários, caches de navegadores, jogos e ferramentas de desenvolvimento, logs e o Windows Update. Também acha arquivos duplicados, pastas vazias e artefatos de projetos (`node_modules`, `target`, `bin/obj`…), e esvazia a Lixeira. |
| **Inicialização** | Lista e ativa/desativa itens das chaves Run, da pasta Inicializar, de tarefas de logon/boot e de serviços automáticos de terceiros. Usa o mesmo mecanismo do Gerenciador de Tarefas. |
| **Ajustes** | 131 ajustes de várias fontes (OmniGet, Win11Debloat, WinUtil, Sophia e hardentools), cada um com o estado atual. |
| **Privacidade** | 701 scripts do privacy.sexy, com perfis "padrão" e "rígido". |
| **Bloqueio de telemetria** | Escreve um bloco marcado no arquivo hosts com a lista do WindowsSpyBlocker e aceita exceções. |
| **Disco** | Mostra o espaço livre, navega pelas pastas maiores, acha arquivos grandes, lê a saúde dos discos (SMART) e roda TRIM/desfragmentação. |
| **Energia** | Troca o plano de energia, cria o plano Desempenho Máximo, mostra o que impede o PC de dormir, liga ou desliga a hibernação e gera o relatório da bateria. |
| **Monitor** | Dá uma nota geral ao PC e mostra CPU, memória, GPU, disco e temperatura, ao vivo se quiser. Também lista os processos e permite encerrá-los. |
| **Segurança** | Verifica Defender, firewall, UAC, Secure Boot, TPM, BitLocker, SmartScreen, Área de Trabalho Remota, SMBv1 e programas de inicialização sem assinatura. |
| **Atualizar programas** | Roda `winget upgrade` e atualiza tudo pelo Scoop e pelo Chocolatey. |
| **Manutenção** | Limpa o DNS e roda SFC, DISM RestoreHealth, limpeza de componentes, reset da Store, reconstrução do cache de ícones, reset de rede e chkdsk. |
| **Modo jogo** | Enquanto um jogo roda, troca o plano de energia, sobe a prioridade e desliga o EcoQoS, e desfaz tudo quando o jogo fecha. Também liga e desliga Game Mode, Game Bar/DVR e HAGS. |
| **Desempenho em jogos** | Mede FPS médio, 1% low e 0,1% low com o PresentMon. Ele é baixado uma vez, com sua permissão, e conferido por SHA-256. |

## Segurança e desfazer

Antes de mudar algo, o WashMyBelly guarda o que for preciso para desfazer:

- **Arquivos** vão para a **Lixeira** ou para a **quarentena** (`%LOCALAPPDATA%\WashMyBelly\quarantine`,
  apagada depois de 7 dias). Caches que o próprio programa recria são apagados direto.
- **Chaves do registro** removidas ganham backup em `.reg`.
- **Ajustes** guardam o valor anterior exato de cada item do registro.
- **Hosts** ganha uma cópia completa do arquivo antes de cada alteração.

O menu **Histórico / desfazer** lista tudo o que foi feito e desfaz o que tiver desfazer. Antes de
ajustes e scripts de privacidade, o programa oferece criar um ponto de restauração.

Alguns caminhos nunca são tocados: `System32`, `WinSxS`, Documentos, Área de Trabalho, pastas de
nuvem, credenciais e as listas de proteção em `data\ours` e `data\mole`. Junções e links também
não são seguidos.

Os dados ficam em `%LOCALAPPDATA%\WashMyBelly`: recibos, backups, quarentena e logs.

## Para quem mantém o projeto

Os catálogos de `data\clean\rules.json` e `data\privacy\scripts.json` são gerados a partir dos
dados originais por dois scripts Node. O Node é necessário só para regerar esses catálogos, não
para usar o programa:

```
node tools/build-clean-catalog.mjs
node tools/build-privacy-catalog.mjs
```

## Licenças

Este port é **GPL-3.0**, como o OmniGet (veja `LICENSE`). Os dados de terceiros mantêm as próprias
licenças. Cada pasta em `data\` traz o seu `LICENSE` e o `SOURCE`:

- privacy.sexy: AGPL-3.0
- BleachBit e Mole: GPL-3.0
- Kudu, Win11Debloat, WinUtil, Sophia Script e WindowsSpyBlocker: MIT
- Bulk Crap Uninstaller (inspiração do desinstalador): Apache-2.0, veja `data\bcu\NOTICE`
- PresentMon: MIT, não incluído
