# Beneficios iOS

App iOS de **estudo** (SwiftUI, iOS 17+) que consome a API de benefícios corporativos (`beneficios-api`). Três perfis: **Colaborador** (saldo, carteiraId copiável, extrato paginado, tentativas de compra e diagnóstico de recusas), **Estabelecimento** (compra com idempotência, confirmação, histórico de vendas e estorno) e **RH** (crédito em carteira). Sem dependências de terceiros.

> Dados fictícios. **Não é produção.** Nenhum segredo, e-mail pessoal ou empresa real no repositório.

> **A IA deste projeto está NÃO APROVADA.** No [test-v8](https://github.com/jotape12-Dev/benefits-intelligence#resultado-do-test-v8-não-aprovado), o assistente reconheceu só 13 de 38 perguntas sobre saldo, a fidelidade financeira de C (a configuração com modelo) ficou em 58/62, a abstenção em 21/30 e duas credenciais fictícias chegaram ao modelo local. A entrega está bloqueada em A, B e C, inclusive no modo por regras, sem modelo. O app mostra respostas desse assistente: não as trate como confiáveis.

[Roteiro de demonstração](https://github.com/jotape12-Dev/benefits-intelligence/blob/main/docs/roteiro.md) · [Telas](#telas)

## Os três repositórios

| Repositório | Papel |
|---|---|
| [beneficios-api](https://github.com/jotape12-Dev/beneficios-api) | Java. Guarda o dinheiro: crédito, compra, confirmação, estorno e o registro de cada tentativa. Decide o que é aceito. |
| [beneficios-ios](https://github.com/jotape12-Dev/beneficios-ios) | App de colaborador, caixa e RH. Fala com o Java para operar e com o BI para perguntar. |
| [benefits-intelligence](https://github.com/jotape12-Dev/benefits-intelligence) | Assistente e painel `/ops`. O assistente lê o Java com o token do próprio titular e explica. O painel tem token próprio e mostra histórico sintético; só em `make demo-ciclo` entram contagens do Java por loja e hora (sem pessoa, carteira ou valor) e relatos escritos no app. Nenhum dos dois autoriza nem movimenta dinheiro. |

## Confirmar uma compra de valor alto

Use duas sessões simultâneas, uma no caixa e outra no aparelho do colaborador. Na configuração padrão da API Java (`25955c4`), o fluxo começa em **R$ 200,00**, inclusive.

1. O estabelecimento toca em **Cobrar**. A resposta `202` traz referência e validade. A compra fica pendente, sem débito e sem opção de estorno.
2. O colaborador abre **Minha carteira → Confirmações** e toca em **Atualizar** se necessário. Confere valor e referência com o caixa antes de tocar em **Mostrar código**. Só o titular recebe o código pelo `GET /carteiras/me/confirmacoes`. Informe os seis dígitos apenas ao caixa. O assistente fica fora desse fluxo.
3. O caixa digita o código na pendência correspondente e toca em **Confirmar compra**. O app envia `POST /compras/{id}/confirmar`. Só o `201` gera recibo e habilita o estorno.

O prazo padrão de confirmação é de cinco minutos. Na mesma carteira, o limite é de **duas pendências por estabelecimento** e **cinco no total**, somando todos os estabelecimentos. O Java conta as compras não confirmadas criadas nos últimos cinco minutos, inclusive as que esgotaram as tentativas. Só a confirmação libera uma vaga antes de terminar esse prazo, contado desde a criação de cada pendência.

O app usa o relógio do aparelho para exibir as pendências e habilitar a confirmação. Se estiver adiantado, a carteira pode ocultar um código ainda válido e o caixa pode encerrar o prazo antes do servidor. O Java verifica a validade na confirmação.

Cada erro de código conta uma tentativa. O Java responde com 401 inclusive no terceiro erro e sinaliza o bloqueio com 423 na próxima tentativa. Um 409 na confirmação pode significar vencimento ou uso anterior. Se a resposta se perder, peça ao colaborador que confira o extrato antes de cobrar de novo.

Cada toque em **Confirmar compra** envia o código no máximo uma vez. Se a sessão venceu ou está perto de vencer, o app tenta renová-la antes do envio. Se o servidor rejeitar essa renovação, o app encerra a sessão sem enviar o código. Um 401 da confirmação pode indicar um erro de código já contabilizado. O app mantém a pendência e a sessão, limpa o campo e aguarda nova digitação e novo toque.

O caixa mantém as referências só na sessão atual. Sair ou fechar o app pode deixá-las inacessíveis até vencerem. A tela do colaborador oculta o código ao perder o foco. Atualize a lista para verificar se a compra ainda está pendente.

## Entender uma compra recusada

Uma compra recusada não aparece no extrato. O colaborador vê as tentativas, abre uma delas e toca em **Entender esta compra** para receber o motivo registrado e o saldo no momento da decisão. Também pode perguntar sobre uma compra com suas palavras, continuar a busca quando restam tentativas a consultar, e procurar estabelecimentos próximos que aceitam a categoria, por bairro ou localização aproximada.

Quando a recusa foi por categoria e tem até 3 dias, o colaborador também pode tocar em **Relatar esta recusa**. Ele escreve o texto, revisa e só então toca em **Enviar relato**. O app envia a tentativa e o texto, uma vez por toque, e nunca reenvia sozinho. Se a resposta se perder, o app avisa que não sabe se o relato chegou. O serviço aceita um relato por pessoa, loja e dia, guarda um código no lugar do nome e não muda o resultado da compra. A rota só fica ligada em [`RELATO=app make demo-ciclo`](https://github.com/jotape12-Dev/benefits-intelligence#ver-uma-recusa-virar-alerta). Nos outros modos, o app mostra que o ambiente não recebe relatos. O resumo para atendimento, que aparece quando nenhuma compra é encontrada, continua sem envio.

O diagnóstico depende da [API com evidência de tentativas](https://github.com/jotape12-Dev/beneficios-api) e do serviço [Benefits Intelligence](https://github.com/jotape12-Dev/benefits-intelligence), que roda localmente (`DIAGNOSIS_BASE_URL` em `Config/Debug.xcconfig`, padrão `http://localhost:18000`). A instância pública de demonstração da API foi atualizada em 25/12/2026 para a API `f185f8f` (migração `V10`) e expõe a evidência de tentativas; o diagnóstico em si continua exigindo o Benefits Intelligence local. As limitações e os resultados medidos estão no README do Benefits Intelligence.

## Por que meu saldo mudou?

Em **Minha carteira**, abaixo dos saldos, **Por que meu saldo mudou?** consulta o Benefits Intelligence e mostra a resposta dele: o texto e, por carteira, cada crédito, compra e estorno dos últimos 7 dias, com data, valor e a compra que o estorno devolveu. A entrada só aparece com `DIAGNOSIS_BASE_URL` configurada.

- **O app não calcula.** Saldos, somas e ordem são os da resposta. Datas aparecem no horário de São Paulo, como no texto do serviço. A tela Minha carteira usa o fuso do aparelho.
- **Uma consulta por toque.** Abrir a tela pergunta uma vez, sem valor, data nem compra. Se falhar, o app não refaz sozinho: mostra o erro e **Tentar novamente**. A exceção é a sessão vencida: o app a renova e repete a consulta que o serviço recusou com 401.
- **Limites da resposta à vista.** "Lista incompleta" aparece antes do texto. Se o serviço não conseguiu conferir o saldo com o extrato, a tela mostra esse aviso no lugar de números.
- **Serviço antigo.** Um BI anterior a `bf24fae` entende a pergunta como sendo sobre uma compra. O app avisa que o ambiente ainda não responde sobre saldo.
- **Privacidade.** A resposta fica só na memória da tela. O app não a grava nem registra em log.

**Não medido.** Esta classe de pergunta não passou por avaliação de acerto. O botão envia sempre a mesma frase, reconhecida por regra. Escrita de outro jeito em **Perguntar sobre uma compra**, a pergunta pode não ser reconhecida.

## O que é / o que não é

| É | Não é |
|---|---|
| Projeto de estudo de cliente iOS contra uma API local ou de demonstração | App publicado, em produção ou em loja |
| Módulo `BeneficiosCore` testado sem backend (URLProtocol falso + fixtures reais) | Garantia de comportamento do backend: a verificação contra o backend real é uma suíte separada |
| Compra e crédito com `Idempotency-Key` reutilizada em reenvios incertos | Prova de "exatamente uma vez" fim a fim |

## Arquitetura

```
App/                      SwiftUI: Views, ViewModels (@Observable), composição   (sem rede nas Views)
AppTests/                 testes de ViewModel com MockBeneficiosAPI
Sources/BeneficiosCore/   módulo SwiftPM local (sem dependências)
  BeneficiosAPI           protocolo; URLSessionBeneficiosAPI (real) e MockBeneficiosAPI (testes/previews)
  PurchaseAttempt         chave de idempotência por tentativa, reentrância e reset
  SessionStore            Keychain (JSON da Session) e InMemory
  Money, ISO8601Date, JWTDecoder, APIError, APIConfiguration
Tests/BeneficiosCoreTests/  XCTest + Fixtures/ (respostas reais capturadas do backend 30b1016)
Config/                   xcconfig + Info-Debug.plist / Info-Release.plist (ATS)
project.yml               XcodeGen (o .xcodeproj não é versionado)
```

Decisões relevantes:
- **Dinheiro** é `Int64` em centavos; sem `Double`/`Float`. `Money.format` é manual (sem `Locale`, espaço comum em vez de NBSP; a UI não deve comparar com `NumberFormatter`).
- **`Money.parse` (regra fechada)**: vírgula é o separador decimal; ponto só como milhar (grupos de exatamente 3 dígitos, primeiro grupo de 1–3 dígitos sem zero à esquerda: `1.234,56`); ponto decimal só com 1–2 dígitos e sem vírgula (`10.50`); ponto + exatamente 3 dígitos sem vírgula (`1.000`, `0.001`) é **ambíguo e rejeitado**; zero à esquerda, > 2 casas, valor ≤ 0, vazio e overflow retornam `nil`.
- **Sessão**: token e expiração no Keychain (`WhenUnlockedThisDeviceOnly`). O perfil vem do claim `perfil` do JWT decodificado **sem validar assinatura**: serve só para rotear a tela; a autorização é do backend. O `SessionManager` renova a sessão com o refresh token rotativo, uma renovação por vez.
- **Rede**: `URLSessionConfiguration.ephemeral` (sem cache em disco nem cookies), timeout 30 s por requisição e 60 s por recurso (o lock timeout do backend é 5 s e o 503 precisa chegar limpo). Nada de token/senha em log; `Session` redige o token ao imprimir.
- **Datas**: o backend emite 0 a 9 dígitos de fração; decoder próprio.
- **Erros**: `ProblemDetail` com todos os campos opcionais (o backend não envia `type`). 401 no login = credenciais inválidas; 401 em `/confirmar` mantém a sessão e não dispara reenvio. O detalhe reconhecido permite mostrar a mensagem específica de código incorreto. Um 401 no estorno renova a sessão, mas não reenvia: o app pede um novo toque. Outros 401 autenticados acionam o tratamento de sessão; 503 = tente novamente com a **mesma** chave; 422 de compra tem mensagem única (o backend usa o mesmo `detail` para saldo e categoria).
- **Idempotência**: a chave nasce na primeira tentativa e é reutilizada após 503, rede/timeout, 500/502/504 e resposta ilegível; nova após 2xx, mudança de carteira/valor ou erro definitivo. `reset()` (logout/401) libera a tentativa em voo; um envio antigo que terminar depois é descartado (`superseded`). `alreadyInFlight` e `superseded` são no-op para a UI.
- **Crédito do RH**: também envia `Idempotency-Key`. Depois de falha de rede, 5xx ou resposta ilegível, o app diz que o crédito pode ter sido feito e o botão vira **Tentar novamente**, com a mesma chave. A chave é guardada por carteira e valor. Se o RH tentar enviar outro crédito antes de resolver esse, nada sai sem confirmação: o alerta oferece voltar ao anterior ou creditar mesmo assim. Chave nova só após sucesso, recusa definitiva ou confirmação de outro crédito.
- **ATS**: exceção só em Debug (`NSAllowsLocalNetworking`); Release exige https (checado em CI por `scripts/check-ats.sh`).

## Como rodar o app

1. Escolha **um** caminho para o backend local.
   - **Com o assistente**, execute `make demo-ios` na raiz do [Benefits Intelligence](https://github.com/jotape12-Dev/benefits-intelligence#usar-o-ios-o-java-e-o-bi-juntos). Aguarde `Demo conferida`. O comando sobe o Java em `localhost:8080` e o BI em `localhost:18000`, como espera o app Debug. Use o mesmo Java para o login e o diagnóstico. Uma segunda instância pode rejeitar a sessão do app. Se você trocou de servidor, saia da conta e entre novamente.
   - **Só Java**, para testar saldo, extrato, compra e estorno sem diagnóstico ou alternativas, siga o [guia da API](https://github.com/jotape12-Dev/beneficios-api) e suba o perfil `local` em `localhost:8080` com o seed fictício.
2. `brew install xcodegen` (CI usa 2.49.1) e `xcodegen generate`.
3. Abra `BeneficiosApp.xcodeproj`, escolha um simulador iPhone e rode. Debug aponta para `http://localhost:8080` (`Config/Debug.xcconfig`; se o simulador não alcançar `localhost`, troque por `127.0.0.1`).
4. Usuários fictícios do seed local (senha `password`, **só perfil local**): `rh.demo@example.invalid` (RH), `colaborador.demo@example.invalid` (Colaborador), `estabelecimento.demo@example.invalid` (Estabelecimento, REFEICAO). O app não embute senha.

Em **Minha carteira**, o colaborador pode copiar o identificador da carteira. No caixa, toque em **Colar** ao lado do campo de carteira, confira o identificador completo, mostrado abaixo do campo, e informe o valor. O app só recebe o texto após o toque e valida o UUID antes de liberar a cobrança. O RH também pode colar pelo menu do campo de texto.

## Demonstração pública da API

O dono mantém uma API de demonstração em **https://beneficios-api-production.up.railway.app** (Swagger: `/swagger-ui/index.html`; repositório da API: https://github.com/jotape12-Dev/beneficios-api). **Aviso:** demonstração de estudo com dados fictícios, **não é produção**; usuários e a senha `password` são públicos e qualquer pessoa pode creditar, comprar e estornar, então os saldos podem estar alterados; sem garantia de disponibilidade nem de preservação dos dados; sem SLA.

Como apontar o app para ela (verificado em `Config/*.xcconfig`, `project.yml`, `Info-*.plist` e `APIConfiguration`): a URL vem do build setting `API_BASE_URL`, definido em `Config/Debug.xcconfig` e `Config/Release.xcconfig` e repassado ao Info.plist. Edite a linha correspondente, mantendo o truque `$(SLASH)` (definido como `SLASH = /` no topo de cada xcconfig; um `//` literal é lido como comentário no xcconfig):

```
API_BASE_URL = https:$(SLASH)$(SLASH)beneficios-api-production.up.railway.app
```

Depois rode `xcodegen generate` e compile. Confirmado: com essa linha, `xcodebuild -showBuildSettings` resolve `API_BASE_URL = https://beneficios-api-production.up.railway.app` em Debug e em Release, e `scripts/check-ats.sh` continua passando. É https, então não precisa de exceção ATS; `APIConfiguration` aceita https em Debug e em Release. **Não verificado:** login/uso real do app contra essa URL por mim. O padrão do repositório continua `http://localhost:8080` em Debug e o domínio `.invalid` em Release; não commite a troca sem decisão do dono.

## Como rodar os testes

```bash
xcodegen generate
xcodebuild test -project BeneficiosApp.xcodeproj -scheme BeneficiosApp \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'   # ou qualquer simulador iPhone disponível
```

- O scheme roda `BeneficiosCoreTests` e `AppTests` no simulador. Os testes de Keychain precisam do simulador e de assinatura ad-hoc (não passe `CODE_SIGNING_ALLOWED=NO`).
- `swift test` (macOS) roda o Core, mas pula o teste de Keychain.
- Os testes desse scheme independem do backend. Nas fixtures de `Tests/BeneficiosCoreTests/Fixtures` o token está redigido.
- Cada `xcodebuild` imprime um "Executed N tests" **por bundle** (Core e App); some os dois.

### Testes de interface contra Java local

Use o seed padrão da API em uma base **isolada e descartável**, sem pendências anteriores. `UITests/ConfirmationUITests` tem cinco testes:

- **Confirmação:** credita, cobra um valor alto, erra o código, confirma e repete o POST para conferir um único débito. O teste lê o código como titular e o digita; o `.xcresult` pode conter esse texto, então mantenha-o local e descarte-o.
- **Colar no caixa** e **colar no RH:** copiam o identificador da carteira e conferem o campo. Substituem a área de transferência do simulador.
- **Maior texto:** confere que os botões não partem palavras no caixa e no histórico.
- **Histórico de vendas:** cria 21 compras, estorna a mais recente, confere um único estorno e carrega a segunda página. Exige a API no commit `7f9c263` ou posterior.

Com o projeto gerado e a API na porta local escolhida, execute o exemplo ajustando a porta e o simulador. Sem a variável de ambiente local, os cinco são pulados.

```bash
TEST_RUNNER_CONFIRMATION_LOCAL_URL=http://127.0.0.1:19761 \
  xcodebuild test -project BeneficiosApp.xcodeproj -scheme BeneficiosUITests \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:UITests/ConfirmationUITests -parallel-testing-enabled NO
```

### Testes de interface do saldo e do relato

Estes testes dependem de uma demo local e só rodam quando ela é declarada. Sem a variável, são pulados. Com ela, qualquer dado que falte é falha.

| Teste | Demo no Benefits Intelligence | Variável |
|---|---|---|
| `UITests/BalanceChangeUITests` | `make demo-ios` | `TEST_RUNNER_SALDO_DEMO=1` |
| `CollaboratorJourneyUITests/testContinuesSearchAgainstRealServices` | `make demo-ios`; grava 16 compras e desarruma o seed para os demais | `TEST_RUNNER_BUSCA_DEMO=1` |
| `UITests/ReportUITests` | `RELATO=app make demo-ciclo`, à espera do envio | `TEST_RUNNER_RELATO_DEMO=1` |

`UITests/SearchContinuationUITests` não precisa de demo nem de variável: o próprio teste responde pelo Java e pelo BI.

Informe os endereços em `TEST_RUNNER_BENEFICIOS_API_BASE_URL` e `TEST_RUNNER_BENEFICIOS_DIAGNOSIS_BASE_URL`. Os testes do saldo comparam a aparência da tela com a declarada: para o modo escuro, use `xcrun simctl ui <simulador> appearance dark` e `TEST_RUNNER_SALDO_ESCURO=1`. Um simulador recém-criado pode precisar reiniciar para aplicar a aparência.

## CI

GitHub Actions, runner `macos-26`, Xcode 26.6, XcodeGen 2.49.1 (zip verificado por SHA-256; ver abaixo). O simulador é resolvido dinamicamente por UDID em `scripts/ci-test.sh` (iPhone do runtime iOS mais novo disponível, boot explícito, uma repetição se o destino não for encontrado); versões de Xcode e runtimes são registradas no log. Cada job publica o log completo e o `.xcresult` como artefato. Código compatível com iOS 17.0 e sem APIs do Xcode 27.

São dois jobs em paralelo:

- **Core + App**: testes unitários e cobertura, cerca de 7 min.
- **Interface sem serviços**: `UITests/SearchContinuationUITests`, de 12 a 20 min (10 execuções em 2026-12-26). Falha se o filtro não encontrar nenhum teste. Os demais testes de interface exigem a demo local e não rodam no CI.

**Procedência do hash do XcodeGen:** o SHA-256 de `xcodegen.zip` 2.49.1 foi conferido em 2026-12-15 contra o campo `digest` da API de releases (`gh api repos/yonaskolb/XcodeGen/releases/tags/2.49.1 --jq '.assets[]|{name,digest}'`). Para atualizar, troque versão (URL) e hash juntos em `.github/workflows/ci.yml`, relendo o `digest` da nova release. Limite: o digest é calculado pelo GitHub; não há assinatura do mantenedor.

## Limites honestos

- O access token em uso não é revogado antes de expirar. Se o servidor rejeitar a renovação, a sessão termina e o app volta ao login.
- O **Histórico de vendas** vem do servidor e recarrega da primeira página ao abrir ou ao puxar a lista. Não mostra a carteira, porque a API a omite. A lista **Compras desta sessão** some ao sair.
- O histórico exige a API no commit `7f9c263` ou posterior. Em um servidor anterior, a tela avisa que ele não oferece a função; o estorno por ID continua disponível.
- Se a resposta de um estorno se perder, o app não reenvia. O caixa deve atualizar o histórico para saber se ele foi feito.
- Se o resultado de uma compra for incerto (ex.: 503) e o usuário **mudar o valor e depois voltar ao original**, a chave é nova e pode haver compra duplicada real.
- Se `reset()` (logout/401) ocorrer com uma compra em voo, o resultado desse envio é descartado (`superseded`): **a compra pode ter sido efetivada no servidor** sem aparecer no histórico da sessão.
- **Crédito e versão da API**: o app só evita o crédito em dobro com uma API que tenha a migração `V10` (`beneficios-api#14`). Uma API anterior ignora a chave, e **Tentar novamente** pode creditar duas vezes, embora a tela diga que não. No sentido inverso, um app anterior a esta versão não consegue creditar na API nova (`400`).
- **App fechado ou sessão encerrada com crédito incerto**: a chave fica só na memória e se perde. O crédito pode ter sido feito, e ao reabrir o app não há aviso nem proteção: creditar de novo é outro lançamento, sem estorno. O RH não tem extrato no app; peça ao colaborador que confira o dele antes.
- O app não distingue um replay idempotente da primeira execução (a resposta é idêntica).
- Sem QR/scanner; sem teste em dispositivo real; sem auditoria completa de VoiceOver (só rótulos básicos).
- Os testes unitários provam o cliente contra respostas gravadas, não contra o backend vivo.
- O iOS pode oferecer salvar a senha do login (comportamento padrão do sistema; o app não a guarda). Reinstalar o app não apaga o Keychain: o token é restaurado até expirar.
- O backend, inclusive a instância pública de demonstração, não é produção; não há afirmação de números de concorrência além do README da API.

## Telas

Capturas de 26/12/2026, num simulador de iPhone 17 contra a demo local, com dados fictícios.

| Login | RH confere antes de creditar | Caixa aguardando o código |
|---|---|---|
| <img src="docs/screenshots/login.png" alt="Login com campos rotulados" width="260"> | <img src="docs/screenshots/rh.png" alt="Folha com valor e carteira antes de creditar" width="260"> | <img src="docs/screenshots/confirmacao-caixa.png" alt="Compra pendente no caixa, com referência e campo do código" width="260"> |
| **Carteira, com compra a confirmar** | **Confirmações, código oculto** | **Por que meu saldo mudou?** |
| <img src="docs/screenshots/colaborador.png" alt="Saldos por carteira e aviso de compra a confirmar" width="260"> | <img src="docs/screenshots/confirmacao-carteira.png" alt="Pendências com valor, referência e código oculto" width="260"> | <img src="docs/screenshots/saldo-mudou.png" alt="Resposta sobre a mudança do saldo" width="260"> |
| **Recusa explicada** | **Alternativas próximas** | |
| <img src="docs/screenshots/recusa.png" alt="Recusa por categoria com motivo e explicação" width="260"> | <img src="docs/screenshots/alternativas.png" alt="Estabelecimentos fictícios do bairro" width="260"> | |

Fluxo e textos de erro das telas: [docs/UI.md](docs/UI.md).

## Licença

[MIT](LICENSE). Projeto de estudo com dados fictícios, sem garantia.
