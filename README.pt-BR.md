# Fumes

[English](README.md)

O Fumes mostra o uso das assinaturas na barra de menus do macOS 14 ou posterior. Ao lado de cada logo, você vê o maior percentual de uso atual do Claude Code, do Codex ou do Gemini (Antigravity). Clique numa barra para ver o histórico daquela janela de cota. O traço vertical marca o tempo decorrido.

O app segue o idioma do Mac. Para mudar apenas o idioma deste app, abra **Ajustes do Sistema → Geral → Idioma e Região → Aplicativos**. Escolha inglês ou português do Brasil. O português de Portugal também usa a tradução brasileira. O idioma padrão é inglês. Datas, dias da semana e números seguem os ajustes regionais.

## Instalar pelo Homebrew

O cask exige um Mac com chip da Apple e macOS 14 ou posterior. Depois que a primeira versão for publicada, execute o comando abaixo.

```sh
brew install --cask andremorata/tap/fumes
```

O [Homebrew 6](https://docs.brew.sh/Tap-Trust) confia apenas neste cask quando você usa o nome completo. Não é preciso executar `brew trust` separadamente.

O Fumes é gratuito e usa a [licença MIT](LICENSE). É um projeto independente, sem vínculo com Anthropic, OpenAI ou Google.

Os logos monocromáticos vêm da [Lobe Icons](https://github.com/lobehub/lobe-icons/tree/c71762f85b4eb965f369de91a1063cd5cebbd623/packages/static-svg/icons), sob [licença MIT](Sources/FumesCore/Resources/LobeIcons-LICENSE.txt). As marcas pertencem aos respectivos titulares.

## Compilar, testar e abrir

Use o Xcode com Swift 5.10 ou posterior. Abra `Package.swift` no Xcode ou rode estes comandos na raiz do projeto.

```sh
./scripts/build.sh build/novo/Fumes.app
python3 scripts/test.py build/novo/Fumes.app
open build/novo/Fumes.app --args --demo
```

O destino padrão dos dois scripts é `build/novo/Fumes.app`. O script de compilação assina uma cópia temporária com assinatura ad hoc e hardened runtime. Verifica a assinatura e instala o app por renomeação atômica. Saia da versão anterior antes de abrir a nova.

Os testes usam Python 3 e CLIs falsas. Para rodar o teste opcional sem login, defina `FUMES_TEST_CLI` com o caminho do executável oficial do Codex. Ele usa pastas temporárias para `HOME` e `CODEX_HOME`. A demonstração usa dados fictícios em memória. Os testes executam uma cópia temporária do app e salvam 16 capturas em `build/screenshots/en/` e `build/screenshots/pt-BR/`.

A versão vem de `CFBundleShortVersionString` em `Support/Info.plist`. Use `make test` para compilar e testar localmente. Use `make zip` para empacotar o app existente. A assinatura local é ad hoc, a menos que você defina `CODESIGN_IDENTITY`. O fluxo de publicação confere se a tag corresponde à versão, assina com Developer ID, solicita a notarização, anexa o comprovante ao app e gera o ZIP final.

## Configurar as integrações

Abra o app sem `--demo` e clique na engrenagem. Entre em cada cliente oficial antes de ativá-lo. Integrações, alertas e início automático vêm desligados. Uma atualização preserva os ajustes.

A busca inclui `~/.local/bin`, `/opt/homebrew/bin` e `/usr/local/bin`. Clique em **Escolher…** para indicar o executável oficial. A seta circular atualiza na hora. As consultas automáticas ocorrem a cada 5 minutos. Após uma falha, o intervalo entre as tentativas aumenta.

- **Claude Code** usa `claude -p /usage` com ferramentas, servidores MCP externos e persistência de sessão desativados para essa consulta. O app lê só os limites gerais de sessão e semana em `usage_report`. O consumo pode diminuir se a CLI informar uma correção.
- **Codex** usa o [app-server](https://developers.openai.com/codex/app-server/) por stdio e chama `account/rateLimits/read`. O evento parcial `account/rateLimits/updated` provoca nova leitura. A duração identifica a janela. O ChatGPT na web pode ter outros limites.
- **Gemini (Antigravity)** usa `agy usage --json`. O app lê só os grupos `gemini-5h` e `gemini-weekly`. Precisa da fração restante para mostrar o percentual e da data de renovação para fazer a previsão. O [Gemini na web](https://gemini.google.com/usage) pode mostrar outra cota.

As consultas de Claude e Antigravity usam a pasta de trabalho `/`. Cada uma tem limite de 15 segundos e 1 MiB de saída. O app só informa problemas de login quando esses clientes retornam um código estruturado de autenticação. Não interpreta texto livre para obter cotas.

## Histórico, alertas e privacidade

O Fumes lê as cotas pelas CLIs oficiais que você ativa. Guarda percentuais de uso, janelas de cota, horários de leitura, datas de renovação e marcações de alerta. Não salva prompts, tokens nem respostas brutas das CLIs. Os clientes oficiais cuidam da autenticação e da rede.

- O histórico cobre hoje e os 29 dias locais anteriores. Uma leitura vence em 1 hora ou na renovação, o que ocorrer primeiro. Só uma leitura do ciclo seguinte confirma a renovação. A tolerância é de 2 minutos.
- Cada janela grava no máximo uma amostra por ciclo a cada 5 minutos, salvo alertas. O painel e os alertas usam cada leitura aceita. O macOS só pede permissão ao ligar os alertas. Escolha 70%, 85%, 95%, risco de esgotamento ou renovação confirmada. Se o uso cruzar vários limites, só o maior selecionado dispara o alerta. O app sugere o provedor de menor pico entre os que têm todas as janelas disponíveis e abaixo de 70%.
- O gráfico conta aumentos sobre o máximo observado no ciclo. Cada aumento é atribuído ao dia local da leitura final. Lacunas acima de 1 hora que cruzam a meia-noite ficam de fora. A comparação mostra o uso de hoje menos a média diária em pontos percentuais. Exige variação medida hoje e dados de 3 dos 7 dias anteriores ou 10 dos 29 anteriores.
- A previsão curta exige 3 leituras com aumento ao longo de pelo menos 15 minutos nas últimas 2 horas. As pausas não podem superar 1 hora. Janelas de 24 horas ou mais usam a média do ciclo após 24 horas decorridas. Só há estimativa se o esgotamento for previsto antes da renovação.
- O SwiftData guarda métricas, datas e marcações de alerta em `~/Library/Application Support/Fumes/`. As preferências ficam no domínio `com.andremorata.fumes`, inclusive os caminhos escolhidos. O histórico não separa contas do mesmo provedor.
- Para apagar tudo, desligue o início automático e saia do app. Se instalou pelo Homebrew, execute `brew uninstall --cask --zap fumes`. Caso contrário, apague a pasta de dados e o app e execute `defaults delete com.andremorata.fumes`. Limpe as notificações já entregues na Central de Notificações.
