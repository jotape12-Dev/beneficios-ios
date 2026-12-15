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

## Falta — (c) UI SwiftUI do colaborador (SPEC §9)
Nada da UI escrito ainda. Plano:
1. `AttemptsViewModel` (lista `/carteiras/me/tentativas`, paginação, offline/erro) + `AttemptDetailViewModel`.
2. `DiagnosisViewModel`: pergunta opcional, `DiagnosisRunner` com progresso genérico, cancelamento, descarte de resultado antigo (geração), NEEDS_SELECTION → escolher candidato, INSUFFICIENT_EVIDENCE → rascunho revisável/descartável, pendência sem tela de OTP.
3. Views: Carteira → "Tentativas recentes" → Detalhe → "Entender esta compra"; frase + detalhes expansíveis + data da decisão + fonte + próximo passo; accessibilityIdentifiers estáveis; Dynamic Type/VoiceOver/escuro; BRL; fuso.
4. Composição: `DIAGNOSIS_BASE_URL` opcional em `APIConfiguration`; sem ela, botão de diagnóstico oculto. Caches na VM, descartados no logout (`tearDown`).
5. Testes de VM; XCUITest com stack local real (pendente).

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
