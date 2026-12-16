# Checkpoint M7 iOS — Agente Trilho

Branch `feat/intelligence` (clone `beneficios-ios-trilho`, sem push). Base `65bacd4`. Estado: revisão da Mira
**aprovada em `73bff5a`** (IOS-M7-5 corrigido em `62ca123`); QA da Prova **aprovado funcionalmente em `62ca123`**;
defeitos de TESTE apontados pelo QA corrigidos no commit seguinte a este texto (ver "QA").

## Commits
- Núcleo: `56fa40f` `443d06a` `cfb094e`; (a) `c09f3a4` `0d9e3ce`; (b) `f6d191a` `4f105d5`; WIP UI `1635275` `b6af2d8`.
- `2ab777d` Core: `GET /v1/merchants/nearby` (lat/lon arredondados a 2 casas; bairro XOR posição; erros sem requestId).
- `0f8203c` App: alternativas com MapKit + lista equivalente; override de destino/reset de sessão só em Debug.
- `fc84c6f` Mira BAIXA: cancelar nunca repete pela rota normal (teste falha sem a correção).
- `efeedd4` Mira MÉDIA: detalhe reflete a tentativa escolhida em NEEDS_SELECTION (topo, data, histórico, alternativas).
- `0720eee` "Perguntar sobre uma compra" (sem tentativa definida; valor/data => `filters`) + alvo XCUITest.
- `bb10cfa` `59f6a95` XCUITest estável; correção de Dynamic Type de acessibilidade em Alternativas.

- `73bff5a` Mira M7: "Perguntar de novo" segue a escolhida; "cerca de N m"; toque duplo na localização.
- `62ca123` Mira IOS-M7-5: editar valor/data descarta a escolha (pergunta geral).

## QA (Prova @62ca123) — defeitos de teste
- `testPendingHasNoCodeEntry` (meu): rola até `attempt.pendingNotice` (lista preguiçosa em AXL).
- Os testes `testLogoutAndSwitchUser…` e `testIOSM75…` são da Prova (`beneficios-ios-prova-m7-*`, não editados por mim).
  Criei equivalentes na minha suíte: `testLogoutAndSwitchUserLeavesNoDiagnosis` (colaborador -> RH -> colaborador) e
  `testEditingAmountAfterCancelledSelectionUsesNewAmount` (IOS-M7-5 no fluxo real: os filtros só reaparecem em
  idle/falha; cancelar a consulta da escolhida fica determinístico com `BENEFICIOS_UITEST_DIAGNOSIS_DELAY_MS`, gancho
  **só Debug** — ausente do binário Release, conferido com `strings`).
- Causa da falha em AXL na troca de usuário: campo truncado faz o toque pôr o cursor no meio; sobrava resto do usuário
  anterior ("…invalidid" => 401). `replaceText` repete a limpeza até esvaziar.
- Rodadas (stack própria, dataset `trilhom7b`): escuro/AXL 8/8 passaram (após correção); claro/padrão 7 passaram e a
  pendência foi pulada (TTL de 5 min do seed vencido naquela rodada). `xcodebuild test` 226/0; Release compila.

## Verificação (em `59f6a95`, histórico)
- `xcodebuild test` scheme `BeneficiosApp`, iPhone 17 Pro iOS 26.5: **222 passaram, 0 falhas, 0 pulados** (App + Core).
- `swift test`: 129, 1 skip (Keychain sem entitlement), 0 falhas. `scripts/check-ats.sh`: OK.
- XCUITest (scheme `BeneficiosUITests`, separado, exige stack local) contra beneficios-api `f73fd24` +
  benefits-intelligence feat/ops `406d411`: recusa, ambiguidade (F: 2 × R$ 81,00 → escolha mostra a escolhida), falta
  de evidência (rascunho descartável), alternativas por bairro, logout limpa diagnóstico — **5 passaram** em claro/padrão
  e em escuro/`accessibility-extra-large`; pendência **pulada** (seed com TTL de 5 min já expirado na rodada).
- Capturas: `docs/evidence/m7/*.png` (`<cenário>-claro-padrao` e `<cenário>-escuro-ax-xl`).

## Conferência visual (minha, não substitui QA)
- Escuro e XL: textos quebram sem corte; estado de loja é texto + ícone; data da decisão e próximo passo visíveis.
- Achado e corrigido (`59f6a95`): em XL, bairro + "Buscar" lado a lado cortava o texto; o teclado cobria os resultados.
- Não conferido: VoiceOver navegando de ponta a ponta (só rótulos via árvore de acessibilidade); localização real
  concedida (no teste usei bairro; estados negado/indisponível cobertos por testes de VM com localizador falso).

## Limites / decisões para o CTO
- O contrato de merchants não traz coordenadas das lojas (privacidade): o mapa mostra só a **área pesquisada**
  (círculo do raio) e a lista é o conteúdo; não houve mudança de contrato.
- Nomes das lojas em Alternativas vêm do serviço (fictícios do seed, ex.: "Armazém Jardim 55"); "Estabelecimento
  <sufixo>" segue para o local da tentativa (Java não tem nome). Confirmar se Alternativas também deve usar o sufixo.
- XCUITest depende da stack local e de dados do seed relativos à hora; não roda no `xcodebuild test` padrão.

## Comandos
```sh
swift test --scratch-path <scratch>/spm
xcodegen generate && xcodebuild test -project BeneficiosApp.xcodeproj -scheme BeneficiosApp \
  -destination 'platform=iOS Simulator,id=3615D189-775B-44E6-973A-DAB297EEEE83' -derivedDataPath <scratch>/dd
# stack própria (cópia git archive de feat/ops 406d411 em ../bi-trilho-m7):
export DOCKER_HOST=unix://$HOME/.colima/default/docker.sock JAVA_API_CLONE=../beneficios-api-trilho JAVA_API_REF=f73fd24
cd ../bi-trilho-m7 && JAVA_DATASET=trilhom7 API_PORT=18400 JAVA_PORT=18480 ENABLE_STREAMING=true ENABLE_MERCHANTS=true make up && make seed
# XCUITest (aparência: xcrun simctl ui <udid> appearance dark; content_size accessibility-extra-large)
TEST_RUNNER_CAPTURE_VARIANT=escuro-ax-xl xcodebuild test -project BeneficiosApp.xcodeproj -scheme BeneficiosUITests \
  -destination 'platform=iOS Simulator,id=<udid>' -resultBundlePath <scratch>/ui.xcresult
```
