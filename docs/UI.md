# Nota de design da UI (Vitral)

App de estudo, dados fictícios, não é produção. SwiftUI + `@Observable`; sem lógica de rede nas Views.

## Fluxo
Login → roteamento pelo claim `perfil` do JWT (só roteamento; a autorização é do backend) → uma tela por papel:
- **Colaborador**: saldo por carteira (categoria "Refeição"/"Alimentação"), carteiraId copiável (minúsculas), extrato paginado (mais recente primeiro, "Carregar mais", pull-to-refresh que reseta a lista, dedupe por `id`).
- **Estabelecimento**: compra (carteiraId colado + valor), histórico DA SESSÃO com "Estornar", campo para estornar por ID. O histórico se perde ao sair.
- **RH**: crédito (carteiraId colado + valor).
- "Sair" em todas. QR/scanner fora de escopo.

## Estados
carregando (ProgressView), vazio (texto), erro (mensagem pt-BR + "Tentar novamente"), sucesso (recibo).

## Sessão
Keychain via Core. Ao iniciar/foco: expirada (margem 30 s) → limpa e volta ao login com aviso. 401 em rota autenticada → mesmo caminho. 401 no login = "Usuário ou senha inválidos." Logout e 401 chamam `PurchaseAttempt.reset()`.

## Idempotência (compra)
Chave nasce na primeira tentativa e é reutilizada em 503, rede, 5xx e resposta ilegível (resultado incerto); botão vira "Tentar novamente". Chave nova após 201, mudança de carteira/valor ou erro definitivo. Duplo toque ignorado (ViewModel + `PurchaseAttempt`). A UI não afirma distinguir replay de primeira execução.
Limite: se o resultado for incerto e o usuário alterar o valor e depois voltar ao original, a chave é nova e pode haver compra duplicada real.

## Textos de erro (pt-BR, sem detalhe técnico)
| Situação | Texto |
|---|---|
| Login 401 | Usuário ou senha inválidos. |
| Sessão (401) | Sua sessão expirou. Faça login novamente. |
| 403 | Você não tem permissão para realizar esta ação. |
| 404 (estorno) | Compra não encontrada. Verifique o ID informado. |
| 409 (estorno) | Esta compra já foi estornada. |
| 422 compra (A17) | Compra não permitida: saldo insuficiente ou categoria incompatível. |
| 422 estorno | `detail` do backend ("Somente lançamentos de compra podem ser estornados") |
| 503 | O sistema está ocupado no momento. Tente novamente. |
| rede | Não foi possível conectar ao servidor. Verifique sua conexão e tente novamente. |
| 5xx/decoding | Erro temporário no servidor… / Resposta inesperada do servidor… |

## Acessibilidade
Rótulos em campos e botões, Dynamic Type nativo. Sem auditoria completa de VoiceOver (limite declarado).
