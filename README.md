# App iOS — Ventilador (iPhone e Apple Watch)

SwiftUI + CoreBluetooth. O app do iPhone fala por Bluetooth com o ventilador, cai para a rede
local e, por último, para o Home Assistant. Desde o 1.1 leva dentro o app do **Apple Watch**.

Cada `git push` gera dois arquivos no GitHub Actions:

- **Link assinado:** pela conta paga (ad hoc), instalado pelo Safari, com o app do relógio. Não passa
  pelo TestFlight nem pelo App Store Connect. É o mesmo esquema do Nobreak e do Estúdio.
- **AltStore:** sem assinatura e **sem** o app do relógio, porque a AltStore não instala nele.

## Estrutura

```
app-ios/                          ← esta pasta é o repositório
├── project.yml                   XcodeGen: gera o .xcodeproj no GitHub Actions
├── Sources/                      o app do iPhone
│   ├── VentiladorApp.swift       entrada; liga a conversa com o relógio e a atualização
│   ├── FanController.swift       Bluetooth > rede local > Home Assistant
│   ├── ContentView.swift, SettingsView.swift, Intents.swift
│   ├── PonteRelogio.swift        responde aos pedidos do relógio (1.1)
│   ├── Atualizacao.swift         avisa e instala a versão nova; o mesmo arquivo do Nobreak
│   └── Tema.swift                as cores que o Atualizacao.swift usa
├── Relogio/                      o app do relógio (1.1)
│   ├── RelogioApp.swift          a tela: quatro botões e por onde está falando
│   ├── Controle.swift            escolhe o caminho: iPhone ou Bluetooth direto
│   ├── Rede.swift                a rede local e o Home Assistant, sem o iPhone (1.2)
│   └── Radio.swift               o Bluetooth direto com o ventilador
├── Compartilhado/                os dois apps
│   ├── Retrato.swift             o estado que vai do iPhone para o relógio
│   ├── AjustesRemotos.swift      endereços e token que o iPhone manda ao relógio (1.2)
│   └── BuildInfo.swift           reescrito pelo workflow
├── ferramentas/                  icone.py; atualizacao.py (manda o app assinado para o GT-SRV e avisa)
└── .github/workflows/            build-ipa.yml e reexecutar.yml (pede de novo quando o GitHub não tem Mac livre).
                                  O Claude grava em PARA-A-PASTA-.github-workflows e o Move-Item põe aqui
```

## O app do relógio

O relógio tenta nesta ordem (decisão do Gabriel, 26/12/2026):

1. **Bluetooth direto.** Tem 2 s de preferência ao abrir, e a busca continua enquanto o app está na tela: chegou
   perto, conecta. Funciona com o iPhone longe. Ao sair do app, solta o ventilador. O firmware para de anunciar
   enquanto alguém está conectado: com o iPhone ligado nele, o relógio não o acha, e vai pelo iPhone.
2. **Pelo iPhone**, que tem sempre alguma conexão (Wi-Fi ou 5G). Ele faz pelo caminho que tiver. O pedido acorda o app
   dele em segundo plano; não precisa estar aberto. Com o app fechado, a primeira resposta leva alguns segundos
   ("chamando o iPhone…").
3. **A rede do próprio relógio** (1.2), só se o iPhone estiver fora de alcance ou não responder em 7 s: http no IP do
   ventilador e o Home Assistant.

O IP, o endereço do HA e o token vão do iPhone para o relógio sozinhos, quando o Ventilador abre no iPhone ou quando
mudam. Sem conexão, o relógio mostra embaixo dos botões o que cada caminho respondeu. No iPhone, Ajustes › Apple Watch
mostra o que foi enviado e o último pedido que chegou do relógio.

**Ainda não tem:** temporizador e mostrador (complicação).

O relógio precisa do **Modo de Desenvolvedor** ligado (Ajustes › Privacidade e Segurança, no próprio relógio).

## Uma vez só

1. **developer.apple.com › Certificates, IDs & Profiles**
   - **Devices:** o iPhone e o relógio registrados.
   - **Identifiers › + › App IDs › App**, Bundle ID **Explicit**, sem marcar nenhuma capability:
     `com.gtm.ventilador` e `com.gtm.ventilador.watchkitapp`.
2. **GitHub › o repositório do Ventilador › Settings › Secrets and variables › Actions › New repository
   secret**, os mesmos cinco do `nobreak-ios`:

   | Nome | Valor |
   |---|---|
   | `ASC_KEY_ID` | o Key ID da chave da API do App Store Connect |
   | `ASC_ISSUER_ID` | o Issuer ID, no alto da página das Team Keys |
   | `ASC_KEY_P8` | o conteúdo inteiro do `.p8` dessa chave |
   | `APPLE_TEAM_ID` | o Team ID |
   | `APPS_ENVIO` | no WSL do GT-SRV: `python3 ~/apps-iphone/preparar-apps.py --ver` (já copia) |

   O GitHub não mostra de novo o valor de um segredo. Se você não tem mais o `.p8`, crie outra Team Key
   (função **Admin**) em App Store Connect › Users and Access › Integrations.
3. Esta pasta já está ligada ao repositório `GTMoraes/gtm-smart-fan` (26/12/2026).

## Instalar pela primeira vez

O app do Safari é outro app para o iPhone: não enxerga o que está no da AltStore. Só o endereço e o token do Home
Assistant moram no iPhone; Wi-Fi, MQTT e senhas moram no ventilador, e o app novo lê dele.

1. **AltStore, por cima do atual (não apague):** Actions › a execução verde › o resumo traz o link
   `altstore://install?url=…`. Abra no Safari do iPhone. Precisa do AltServer ao alcance.
2. **Link assinado:** o Bark manda **Ventilador: instale por aqui**. Abra no Safari do iPhone › **Instalar**.
   Aparece um segundo Ventilador, ao lado do da AltStore.
3. **Passar o token:** no antigo, Ajustes › **Copiar para o Ventilador novo**. No novo, permita o Bluetooth e a
   rede local e toque em Ajustes › **Trazer do Ventilador antigo** (em até 5 minutos). Ele testa na hora.
   Sem o AltServer por perto, crie outro token: HA › Perfil › Segurança › Tokens de acesso de longa duração.
4. **No relógio:** o app pode chegar sozinho. Se não chegar, no iPhone abra o app **Watch**, role até
   **Apps Disponíveis** e toque em **Instalar** ao lado do Ventilador.
5. Confira em Ajustes › **Apple Watch** (no Ventilador novo): deve dizer **instalado**.
6. Funcionando, apague o da AltStore. Os dois juntos disputam a conexão do ventilador, que aceita uma só.

## Atualizar

```powershell
cd C:\claudin\gtm\2026\random\ventilador-esp32c6\app-ios
git add -A
git commit -m "o que mudou"
git push
```

Em 10 a 20 min o Bark avisa; o toque abre o app e o iPhone pergunta se quer instalar. O relógio atualiza junto.

## Se algo não funcionar

| Sintoma | O que fazer |
|---|---|
| Build vermelho | o erro aparece escrito na execução "Reexecutar quando falta Mac"; ou baixe o artefato `logs` e salve em `app-ios\logs\` |
| "watchOS … must be installed" | a imagem do GitHub veio sem a plataforma: veja o passo "Garantir a plataforma do watchOS" |
| "Link assinado pulado: falta o segredo" | faltou um dos cinco segredos; ponha e rode de novo (Actions › Run workflow) |
| O iPhone instala e o relógio não | o UDID do relógio precisa estar em Devices **antes** do build. O passo "Assinar pela sua conta" diz quantos aparelhos há no perfil do relógio |
| Relógio: "Não alcancei o ventilador" | leia as linhas embaixo dos botões: dizem o que cada caminho respondeu |
| Relógio: "os ajustes não chegaram do iPhone" | abra o Ventilador no iPhone; em Ajustes › Apple Watch, **Ajustes enviados** diz o que foi |

## Correções aplicadas antes do primeiro build (18/09/2026)

O código nunca tinha passado por compilador. Revisão feita antes de queimar
minuto de runner:

- **`SWIFT_VERSION` era `"5.9"`** — valor inválido. O Xcode aceita só as versões
  de *linguagem* (`4.0`, `4.2`, `5.0`, `6.0`) e aborta com
  *"SWIFT_VERSION '5.9' is unsupported"*. Corrigido para **`"5.0"`**.
- **`SWIFT_STRICT_CONCURRENCY: minimal`** adicionado explicitamente. O
  `FanController` é `@MainActor` e conforma a `CBCentralManagerDelegate`, que
  não é isolado. Em modo Swift 5 isso é aviso; em Swift 6 vira erro. Fixar o
  modo evita depender do padrão da versão do Xcode do runner.
- **`UILaunchScreen: {}`** adicionado ao Info.plist. Sem uma launch screen
  declarada, o iOS roda o app em modo de compatibilidade, com letterbox.

Não há ícone de app — o build passa, o iPhone mostra o ícone em branco. Se
incomodar, é só acrescentar um `Assets.xcassets` depois.

Deployment target: iOS 17. Sem dependências externas, sem SPM, sem CocoaPods —
o build é só Xcode e CoreBluetooth.

## A ressalva do LiveContainer

No iOS, o texto de permissão de Bluetooth (`NSBluetoothAlwaysUsageDescription`)
vem do **Info.plist do app hospedeiro**. Um app rodando dentro do LiveContainer
herda as permissões declaradas pelo LiveContainer, não as do próprio app.

- Se o LiveContainer da sua versão declara Bluetooth: funciona direto.
- Se não declara: o iOS mata o app no momento em que o CoreBluetooth sobe, ou
  simplesmente nunca mostra o prompt e o scan não acha nada.

Nesse segundo caso, instale o Ventilador direto numa das três vagas de sideload
da conta gratuita. O app é pequeno e só precisa de renovação a cada 7 dias, que
a AltStore Classic no modo remoto já faz sozinha no seu arranjo atual.

Dá para checar antes: no Files, dentro do app do LiveContainer, procure
`NSBluetoothAlwaysUsageDescription` no Info.plist dele.

## Tela de ajustes e atalhos do iOS (19/09/2026)

- **`SettingsView.swift`** — tela de ajustes, aberta pela engrenagem no canto.
  Nome BLE, passkey de pareamento, rede de casa, AP próprio, mDNS, token, e
  restaurar padrão de fábrica. Tudo mora no ventilador (NVS), não no telefone:
  trocar de celular não perde nada, e a página web mostra os mesmos valores.
  Senhas nunca são lidas de volta — só se existem ou não.

- **`Intents.swift`** — App Intents para o app Atalhos: definir velocidade,
  desligar, programar desligamento e ligar/desligar o Wi-Fi. Entram em
  automações, Siri, botão de ação e widget de Controle.

  > ⚠️ **App Intents provavelmente NÃO aparecem pelo LiveContainer.** O sistema
  > registra intents a partir dos metadados do app *instalado*, e pelo
  > LiveContainer quem está instalado é o LiveContainer. É o mesmo problema da
  > permissão de Bluetooth. Para os atalhos funcionarem, o app precisa ir numa
  > vaga de sideload de verdade. O código fica pronto até lá — não atrapalha
  > nada rodando no LiveContainer.

  Enquanto isso, o caminho que funciona hoje é o app **Atalhos** com a ação
  *Obter conteúdo de URL* apontando para a API HTTP. Ver `PROTOCOLO.md`.

- `UIBackgroundModes: bluetooth-central` foi declarado no `project.yml` para o
  caso de um intent disparar com o app fechado.

## Ícone (20/09/2026)

`Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png` — desenho original,
ventilador de pedestal branco sobre gradiente azul, 1024 × 1024 sem
transparência (o iOS aplica a máscara arredondada sozinho). O `project.yml`
aponta para ele com `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`.

> **Por que não um SF Symbol:** a licença do SF Symbols permite usar os símbolos
> na interface do app, mas **proíbe expressamente usá-los como ícone do app**.
> E, na prática, símbolo é glifo fino — fica ralo num ícone de 60 px. Por isso o
> desenho é próprio.

O gerador está em `ferramentas/icone.py` — rode e substitua o PNG se quiser
mexer nas cores ou no formato das pás.

### O formato do Contents.json importa (corrigido em 20/09/2026)

A primeira versão usava `"scale": "1x"` **sem** `"size"`. O `actool` não
reconhece isso como ícone de app, compila o catálogo sem reclamar, e o
`Info.plist` sai **sem `CFBundleIcons`** — que é exatamente o que o iOS lê. O
app instala com o ícone genérico de blueprint e nada no build avisa.

O formato correto, que é o que o próprio Xcode gera para um ícone único:

```json
{
  "images" : [
    { "filename" : "icon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
```

`size` é obrigatório; `scale` não entra na forma de tamanho único.

Requisitos do PNG: **1024 × 1024, sem canal alfa, sem cantos arredondados** — o
iOS aplica a máscara sozinho.

### Cache de ícone do iOS

Reinstalar por cima costuma manter o ícone antigo na tela de início. **Apague o
app antes de reinstalar** quando estiver testando mudança de ícone.

## Por que os intents não têm parâmetro (20/09/2026)

A primeira versão usava um `@Parameter` de `AppEnum` customizado (`FanSpeed`):
uma ação "Definir velocidade" com uma lista. **O build passava, o app
instalava, e nenhuma ação aparecia no Atalhos.**

Causa: o `appintentsmetadataprocessor` falha em silêncio com tipos customizados
de parâmetro e não gera o diretório `Metadata.appintents` dentro do `.app`. Sem
ele, o iOS não tem o que registrar — e nada no build avisa.

A comparação que resolveu: o **ChargeSpeed**, mesmo autor, mesmo XcodeGen, mesmo
workflow, e até o mesmo `CODE_SIGNING_ALLOWED=NO` — funciona. E os intents dele
não têm parâmetro nenhum. Copiamos essa forma.

Resultado: oito intents sem parâmetro (velocidades 0–3, dois timers, cancelar
timer, ligar Wi-Fi), cada um retornando `ProvidesDialog` para a Siri ter o que
falar.

> Para reintroduzir um parâmetro no futuro: use **tipo primitivo** (`Int`,
> `String`, `Bool`), um de cada vez, e confira o passo
> *"Conferir ícone e App Intents no bundle"* no workflow **antes** de instalar.

## Se os atalhos não aparecerem no app Atalhos

O workflow agora tem um passo **"Conferir ícone e App Intents no bundle"** que
diz, em texto claro, se `Metadata.appintents` foi para dentro do `.app`. Esse
diretório é o que o iOS lê para registrar os intents — sem ele, nenhum atalho
aparece, por mais correto que o Swift esteja.

Se o passo disser **AUSENTE**, o problema é a extração de metadados no build, e
o log do `xcodebuild` aparece filtrado logo abaixo.

Se disser **presente** e mesmo assim não aparecer:

1. **Abra o app pelo menos uma vez** depois de instalar. O iOS só registra os
   App Shortcuts na primeira execução.
2. No app Atalhos, aba **Galeria**, role até o fim — os App Shortcuts aparecem
   agrupados por app. Ou, criando um atalho, toque em **Apps** e procure
   *Ventilador*.
3. Reinicie o iPhone. O índice de atalhos é um cache, e sideload não o invalida
   do mesmo jeito que uma instalação pela App Store.

## Detalhes de implementação que importam

- O scan filtra pelo UUID de serviço, então o app só enxerga o ventilador.
- Ao desconectar, volta a escanear sozinho; o firmware volta a anunciar no
  `onDisconnect`. Andar para longe e voltar reconecta sem tocar em nada.
- O polling HTTP só acontece quando o BLE **não** está conectado — em uso
  normal, o app nunca faz requisição de rede.
- O campo "Host Wi-Fi" no rodapé serve para trocar entre `ventilador.local`
  (ventilador na rede de casa) e `192.168.4.1` (iPhone no AP do ventilador).
- O toggle de Wi-Fi só aparece conectado via Bluetooth, porque é a única via
  que funciona justamente quando o Wi-Fi está desligado.
