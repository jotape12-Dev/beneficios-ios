# Checkpoint M7 iOS — Agente Trilho

Branch `feat/intelligence` (clone `beneficios-ios-trilho`, sem push). Base `65bacd4`.

## Feito (HEAD antes deste arquivo: `4f105d5`)
- `56fa40f` fixtures reais Java f73fd24 (tokens/OTP `<redacted>`).
- `443d06a` Core: 202 pendente (`PurchaseResult`), erros OTP distintos (401 código / 409 / 423), refresh/logout, tentativas.
- `cfb094e` `SessionManager` (single-flight, 1 repetição, refresh rejeitado encerra).
- `c09f3a4` (a) SessionManager plugado no App (`AuthenticatedBeneficiosAPI`, logout revoga refresh best-effort, guarda de geração na troca de usuário).
- `0d9e3ce` achados Mira IOS-1..4.
- `f6d191a` fixtures reais do diagnóstico (feat/stack a6b830e).
- `4f105d5` (b) cliente do diagnóstico: `/v1/diagnoses`, `/v1/attempts`, `/v1/diagnoses/stream` (feat/ops 6eb3d81), `DiagnosisRunner` (503 pré-stream ou queda => rota normal), barreira local de segredo, `localDate` em America/Sao_Paulo.

## Verificação
- `swift test`: 123 testes, 1 skip (Keychain), 0 falhas (em `4f105d5`).
- `xcodebuild test` iPhone 17 Pro iOS 26.5: 160 (67 App + 93 Core), 0 falhas, em `c09f3a4` (não reexecutado depois, por cota).

## (c) UI SwiftUI do colaborador (SPEC §9) — em andamento
- `1635275` WIP: Carteira → Tentativas recentes → Detalhe → "Entender esta compra" (pergunta opcional, progresso
  genérico, cancelar, NEEDS_SELECTION com escolha, rascunho revisável/descartável, data da decisão, fonte, próximo
  passo; pendência sem entrada de OTP). `DIAGNOSIS_BASE_URL` opcional (Debug `localhost:18000`).
- Testes de VM: 18 novos (AttemptsViewModel 7, DiagnosisViewModel 9, composição 2), rodados com `-only-testing`, 0 falhas.

Falta: XCUITest com stack local real; capturas (recusa, ambiguidade, falta de evidência); conferência manual de
Dynamic Type/VoiceOver/escuro; xcodebuild completo final; mapa/alternativas (após M6).

## Comandos
```sh
swift test --scratch-path <scratch>/spm
xcodegen generate && xcodebuild test -project BeneficiosApp.xcodeproj -scheme BeneficiosApp \
  -destination 'platform=iOS Simulator,id=3615D189-775B-44E6-973A-DAB297EEEE83' -derivedDataPath <scratch>/dd
# stack local própria (cópia via git archive, venv próprio, docker-compose verificado por sha256):
export DOCKER_HOST=unix://$HOME/.colima/default/docker.sock JAVA_API_CLONE=../beneficios-api-trilho JAVA_API_REF=f73fd24
cd ../bi-trilho-ops && JAVA_DATASET=trilhostream API_PORT=18300 JAVA_PORT=18380 ENABLE_STREAMING=true make up && make seed
python3 -I scripts/capture-diagnosis-fixtures.py ...        # ver cabeçalho do script
python3 -I scripts/capture-diagnosis-stream-fixtures.py ... # idem
```
Stacks locais estão DESLIGADAS (`make down`); volumes preservados.
