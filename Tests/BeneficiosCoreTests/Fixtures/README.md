# Fixtures Reais da API (`beneficios-api`)

- **Commit exato do backend:** `30b10168d31f8629e1e269ce6ffc55e8054463a5`
- **Origem:** respostas HTTP reais capturadas contra `http://localhost:8080` (seed fictício local).
- **Higiene:** zero JWT real (`accessToken` substituído por `<redacted>` em `login_200.json`) e zero senha.
- **Estrutura:** cada arquivo contém `"_meta"` (`endpoint`, `status`, `contentType`, `datePrecisionDigits`, `backendSha`, `notes`) e `"body"` (JSON exato retornado pelo backend).

## Precisão de Datas ISO-8601 Observada

- **9 dígitos fracionários (nanossegundos):** `login_200.json` (`expiresAt`, gerado por `Instant.now()` em Java).
- **6 dígitos fracionários (microssegundos):** `compra_201.json`, `compra_201_replay.json`, `estorno_201.json`, `extrato_200.json` (`criadoEm`, vindo do PostgreSQL `TIMESTAMPTZ`).
- **0 dígitos fracionários (sem fração):** nenhuma resposta desta captura calhou de cair em nanossegundo exato `000000000`, mas `Instant.toString()` em Java omite a parte fracionária quando `nanos == 0` (ex.: `2026-12-15T03:35:56Z`) — o decoder do `BeneficiosCore` deve aceitar `0`, `3`, `6` e `9` dígitos.

## Índice de Fixtures (21 arquivos)

| Arquivo | Endpoint | HTTP | Content-Type | Precisão data (dígitos) | Observação |
|---|---|---:|---|---|---|
| `login_200.json` | `POST /auth/login` | `200` | `application/json` | 9 | accessToken substituído por <redacted>; expiresAt real do backend (Instant com nanossegundos). |
| `login_401_credenciais.json` | `POST /auth/login` | `401` | `application/problem+json;charset=UTF-8` | — | ProblemDetail sem campo type. |
| `credito_201.json` | `POST /carteiras/{id}/creditos` | `201` | `application/json` | — | Crédito RH na carteira REFEICAO. |
| `saldo_200.json` | `GET /carteiras/me/saldo` | `200` | `application/json` | — | 2 carteiras (ALIMENTACAO e REFEICAO) de colaborador.demo. |
| `extrato_200_vazio.json` | `GET /carteiras/me/extrato` | `200` | `application/json` | — | Extrato vazio (colaborador.outro). |
| `compra_201.json` | `POST /compras` | `201` | `application/json` | 6 | Primeira execução da compra. |
| `compra_201_replay.json` | `POST /compras` | `201` | `application/json` | 6 | Replay idêntico byte-a-byte da mesma Idempotency-Key. |
| `compra_409.json` | `POST /compras` | `409` | `application/problem+json;charset=UTF-8` | — | Mesma Idempotency-Key com valor diferente. |
| `compra_422_saldo.json` | `POST /compras` | `422` | `application/problem+json;charset=UTF-8` | — | Saldo insuficiente (mesmo detail genérico que categoria). |
| `compra_422_categoria.json` | `POST /compras` | `422` | `application/problem+json;charset=UTF-8` | — | Categoria incompatível (REFEICAO em carteira ALIMENTACAO). |
| `compra_400_sem_idempotency_key.json` | `POST /compras` | `400` | `application/problem+json;charset=UTF-8` | — | Header Idempotency-Key ausente. |
| `compra_503.json` | `POST /compras` | `503` | `application/problem+json;charset=UTF-8` | — | Lock timeout determinístico (>5s sob FOR UPDATE). |
| `estorno_403.json` | `POST /compras/{id}/estorno` | `403` | `application/problem+json;charset=UTF-8` | — | Outro estabelecimento tentando estornar compra alheia. |
| `estorno_404.json` | `POST /compras/{id}/estorno` | `404` | `application/problem+json;charset=UTF-8` | — | Compra inexistente. |
| `estorno_422.json` | `POST /compras/{id}/estorno` | `422` | `application/problem+json;charset=UTF-8` | — | Lançamento tipo CREDITO não pode ser estornado. |
| `estorno_201.json` | `POST /compras/{id}/estorno` | `201` | `application/json` | 6 | Estorno total único pelo estabelecimento dono. |
| `estorno_409.json` | `POST /compras/{id}/estorno` | `409` | `application/problem+json;charset=UTF-8` | — | Segundo estorno da mesma compra. |
| `extrato_200.json` | `GET /carteiras/me/extrato` | `200` | `application/json` | 6 | Contém CREDITO, DEBITO e ESTORNO (NON_NULL: campos nulos omitidos). |
| `auth_401_token_ausente.json` | `GET /carteiras/me/saldo` | `401` | `application/problem+json;charset=UTF-8` | — | Filtro Spring Security (sem instance, sem type). |
| `auth_401_token_expirado.json` | `GET /carteiras/me/saldo` | `401` | `application/problem+json;charset=UTF-8` | — | JWT HS256 expirado há 10s (clockSkew=0; filtro sem instance, sem type). |
| `auth_403_perfil_errado.json` | `GET /carteiras/me/saldo` | `403` | `application/problem+json;charset=UTF-8` | — | RH tentando rota de COLABORADOR (filtro sem instance, sem type). |


## Vendas do estabelecimento (beneficios-api 7f9c263, captura local)

| Arquivo | Endpoint | HTTP | Content-Type | Observação |
|---|---|---:|---|---|
| `vendas_200.json` | `GET /estabelecimentos/me/vendas` | `200` | `application/json` | Três vendas, uma estornada; `estornadaEm` só existe na estornada. |

## M7 — inteligência (beneficios-api f73fd24, captura local)

Capturadas por `scripts/capture-java-fixtures.py` contra a API **local** (`SPRING_PROFILES_ACTIVE=local`, seed fictício,
`COMPRA_OTP_TTL=PT20S` para projetar expiração, segredos aleatórios descartados, Postgres efêmero). `accessToken`,
`refreshToken` e o OTP (`codigo`) são substituídos por `<redacted>` antes de gravar; o script aborta se algum valor real
aparecer no arquivo e `IntelligenceAPITests.testFixturesNeverContainSecrets` verifica de novo. Ids/datas são dessa execução.

| Arquivo | Endpoint | Status | Content-Type | Notas |
|---|---|---|---|---|
| `login_200_com_refresh.json` | `POST /auth/login` | `200` | `application/json` | Login com refreshToken/refreshExpiresAt (tokens <redacted>). |
| `refresh_200.json` | `POST /auth/refresh` | `200` | `application/json` | Rotação: par novo (tokens <redacted>). |
| `refresh_401_reuso.json` | `POST /auth/refresh` | `401` | `application/problem+json;charset=UTF-8` | Reapresentar refresh já usado: 401 e família revogada. |
| `compra_202.json` | `POST /compras` | `202` | `application/json` | Pendente de OTP (valor >= limite); sem débito. |
| `compra_202_replay.json` | `POST /compras` | `202` | `application/json` | Replay idêntico da mesma Idempotency-Key pendente. |
| `confirmacoes_200.json` | `GET /carteiras/me/confirmacoes` | `200` | `application/json` | Lista do colaborador; codigo <redacted> (a API devolve o OTP em claro). |
| `confirmar_401_codigo.json` | `POST /compras/{id}/confirmar` | `401` | `application/problem+json;charset=UTF-8` | OTP incorreto (401 do DOMÍNIO, com instance): conta tentativa; não é sessão. |
| `confirmar_401_sessao.json` | `POST /compras/{id}/confirmar` | `401` | `application/problem+json;charset=UTF-8` | Sem Bearer: 401 do filtro de segurança na MESMA rota (sem instance). |
| `confirmar_422_saldo.json` | `POST /compras/{id}/confirmar` | `422` | `application/problem+json;charset=UTF-8` | Saldo insuficiente na confirmação: não consome tentativa; pendência segue PENDENTE. |
| `confirmar_201.json` | `POST /compras/{id}/confirmar` | `201` | `application/json` | Confirmação: débito único. |
| `confirmar_409_usada.json` | `POST /compras/{id}/confirmar` | `409` | `application/problem+json;charset=UTF-8` | Pendência já utilizada. |
| `confirmar_423.json` | `POST /compras/{id}/confirmar` | `423` | `application/problem+json;charset=UTF-8` | Tentativas esgotadas. |
| `confirmar_409_expirada.json` | `POST /compras/{id}/confirmar` | `409` | `application/problem+json;charset=UTF-8` | Pendência expirada (TTL curto do ambiente de captura). |
| `tentativas_200.json` | `GET /carteiras/me/tentativas` | `200` | `application/json` | Lista com REVERSED, DECLINED (saldo e categoria), APPROVED, EXHAUSTED e EXPIRED projetado. |
| `tentativas_200_pagina.json` | `GET /carteiras/me/tentativas` | `200` | `application/json` | Página com nextCursor opaco. |
| `tentativas_200_vazia.json` | `GET /carteiras/me/tentativas` | `200` | `application/json` | Colaborador sem tentativas. |
| `tentativa_200_recusa_saldo.json` | `GET /carteiras/me/tentativas/{id}` | `200` | `application/json` | Recusa com availableCentsAtDecision. |
| `tentativa_200_recusa_categoria.json` | `GET /carteiras/me/tentativas/{id}` | `200` | `application/json` | Recusa de categoria. |
| `tentativa_200_estornada.json` | `GET /carteiras/me/tentativas/{id}` | `200` | `application/json` | DECIDED -> REVERSED com ledger ids. |
| `tentativa_200_esgotada.json` | `GET /carteiras/me/tentativas/{id}` | `200` | `application/json` | 3 CONFIRMATION_FAILED -> EXHAUSTED. |
| `tentativa_200_expirada_projetada.json` | `GET /carteiras/me/tentativas/{id}` | `200` | `application/json` | statusSource PROJECTED_EXPIRY (sem escrita). |
| `tentativa_200_pendente_falhas.json` | `GET /carteiras/me/tentativas/{id}` | `200` | `application/json` | PENDING_CONFIRMATION com reasonCode null; motivos em events (CONFIRMATION_FAILED, CONFIRMATION_DECLINED). |
| `tentativa_404.json` | `GET /carteiras/me/tentativas/{id}` | `404` | `application/problem+json;charset=UTF-8` | Tentativa de OUTRO titular: mesmo 404 de ausente. |
| `tentativas_403_perfil.json` | `GET /carteiras/me/tentativas` | `403` | `application/problem+json;charset=UTF-8` | ESTABELECIMENTO não lê tentativas. |
| `tentativas_400_limit.json` | `GET /carteiras/me/tentativas` | `400` | `application/problem+json;charset=UTF-8` | limit fora de 1..50. |
| `tentativas_401.json` | `GET /carteiras/me/tentativas` | `401` | `application/problem+json;charset=UTF-8` | Sem Bearer. |

## M7 — diagnóstico, streaming e alternativas (benefits-intelligence local, AI_MODE=rules)

Capturadas contra instâncias **locais próprias** (cópias `git archive`, portas 18xxx, seed fictício oficial A–G/L) por
`scripts/capture-diagnosis-fixtures.py`, `scripts/capture-diagnosis-stream-fixtures.py` e
`scripts/capture-merchants-fixtures.py` (só loopback; abortam se token aparecer no arquivo). Corpo SSE é gravado como
texto bruto. `stackSha` = commit do benefits-intelligence usado. Lojas e bairros são fictícios do seed.

| Arquivo | Endpoint | Status | stackSha | Notas |
|---|---|---|---|---|
| `diag_200_aprovada.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | D: aprovada após confirmação. |
| `diag_200_estornada.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | E: estornada. |
| `diag_200_evidencia_insuficiente.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | G: sem correspondência => INSUFFICIENT_EVIDENCE + supportDraft. |
| `diag_200_explicada_categoria.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | A: recusa por categoria. |
| `diag_200_explicada_saldo.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | B: saldo histórico na decisão. |
| `diag_200_pendente.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | C: pendência — STATUS_ONLY, sem OTP. |
| `diag_200_saldo.json` | `POST /v1/diagnoses` | `200` | `bf24fae` | "Por que meu saldo mudou?": evidência STATEMENT com crédito, compra e estorno (Java `255ae57`). |
| `diag_200_saldo_bi_antigo.json` | `POST /v1/diagnoses` | `200` | `16ff87c` | Mesma pergunta em serviço anterior: NEEDS_SELECTION. |
| `diag_200_selecao.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | F: duas tentativas no dia => NEEDS_SELECTION. |
| `diag_200_selecionada.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | F: candidato escolhido. |
| `diag_200_sem_seletor.json` | `POST /v1/diagnoses` | `200` | `a6b830e` | Pergunta livre sem seletor. |
| `diag_401.json` | `POST /v1/diagnoses` | `401` | `a6b830e` | Bearer inválido. |
| `diag_403.json` | `POST /v1/diagnoses` | `403` | `a6b830e` | Perfil RH. |
| `diag_404.json` | `POST /v1/diagnoses` | `404` | `a6b830e` | Tentativa de outro titular. |
| `diag_422_entrada.json` | `POST /v1/diagnoses` | `422` | `a6b830e` | attemptId e filters juntos (proibido pelo contrato). |
| `diag_422_segredo.json` | `POST /v1/diagnoses` | `422` | `a6b830e` | Barreira local de segredo: a pergunta com código é recusada sem eco. |
| `diag_429.json` | `GET /v1/attempts` | `429` | `a6b830e` | Limite por identidade (10/min). |
| `diag_503.json` | `POST /v1/diagnoses` | `503` | `a6b830e` | Java indisponível. |
| `diag_attempts_200.json` | `GET /v1/attempts` | `200` | `a6b830e` | Projeção mínima (reasonCode sempre null). |
| `diag_attempts_200_pagina.json` | `GET /v1/attempts` | `200` | `a6b830e` | Página com nextCursor opaco. |
| `merchants_200_alimentacao.json` | `GET /v1/merchants/nearby` | `200` | `406d411` | Categoria ALIMENTACAO. |
| `merchants_200_bairro.json` | `GET /v1/merchants/nearby` | `200` | `406d411` | Alternativa por bairro, sem localização. |
| `merchants_200_proximos.json` | `GET /v1/merchants/nearby` | `200` | `406d411` | Por posição aproximada (2 casas), raio 2 km. |
| `merchants_200_vazio.json` | `GET /v1/merchants/nearby` | `200` | `406d411` | Nenhum resultado. |
| `merchants_401.json` | `GET /v1/merchants/nearby` | `401` | `406d411` | Bearer inválido. |
| `merchants_403.json` | `GET /v1/merchants/nearby` | `403` | `406d411` | Perfil RH. |
| `merchants_422_ambos.json` | `GET /v1/merchants/nearby` | `422` | `406d411` | Posição E bairro juntos. |
| `merchants_422_nenhum.json` | `GET /v1/merchants/nearby` | `422` | `406d411` | Sem posição nem bairro. |
| `stream_200_explicada.json` | `POST /v1/diagnoses/stream` | `200` | `6eb3d81` | A via stream: progress -> result EXPLAINED. |
| `stream_200_pendente.json` | `POST /v1/diagnoses/stream` | `200` | `6eb3d81` | C via stream: result STATUS_ONLY. |
| `stream_200_selecao.json` | `POST /v1/diagnoses/stream` | `200` | `6eb3d81` | Sem seletor: result NEEDS_SELECTION. |
| `stream_401.json` | `POST /v1/diagnoses/stream` | `401` | `6eb3d81` | Bearer inválido: 401 JSON antes do stream. |
| `stream_404_alheia.json` | `POST /v1/diagnoses/stream` | `404` | `6eb3d81` | Tentativa de outro titular: 404 JSON antes do stream. |
| `stream_422_segredo.json` | `POST /v1/diagnoses/stream` | `422` | `6eb3d81` | Barreira de segredo antes do stream. |
| `stream_503_desligado.json` | `POST /v1/diagnoses/stream` | `503` | `6eb3d81` | ENABLE_STREAMING=false: 503 JSON antes do stream. |
