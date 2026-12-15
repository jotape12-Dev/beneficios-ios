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
