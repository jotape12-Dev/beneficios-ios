# Nota de design da UI (Vitral)

App de estudo, dados fictícios, não é produção. SwiftUI + `@Observable`; sem lógica de rede nas Views.

## Fluxo
Login → roteamento pelo claim `perfil` do JWT (só roteamento; a autorização é do backend) → uma tela por papel:
- **Colaborador**: saldo por carteira (categoria "Refeição"/"Alimentação"), carteiraId copiável (minúsculas), extrato paginado (mais recente primeiro, "Carregar mais", pull-to-refresh que reseta a lista, dedupe por `id`). Ordem da tela: saldos, Confirmações e Tentativas recentes, "Por que meu saldo mudou?" e extrato. Acima dos saldos aparece um destaque só quando há compra a confirmar, com o prazo; ele usa a consulta de confirmações que já existia, guarda apenas a quantidade e o prazo (nunca o código) e some se a consulta falhar.
- **Estabelecimento**: compra (carteiraId colado + valor), "Histórico de vendas" do servidor (mais recente primeiro, "Carregar mais", recarga da página 0 ao abrir ou puxar, dedupe por `lancamentoId`, sem carteira), compras DA SESSÃO com "Estornar" e campo para estornar por ID. A lista da sessão se perde ao sair.
- **RH**: crédito (carteiraId colado + valor).
- "Sair" em todas. QR/scanner fora de escopo.

## Estados
carregando (ProgressView), vazio (texto), erro (mensagem pt-BR + "Tentar novamente"), sucesso (recibo).

## Sessão
Keychain via Core. Ao iniciar e ao voltar a ativo (`scenePhase == .active`): expirada (margem 30 s, `Session.isExpired`) → limpa e volta ao login com aviso. 401 em rota autenticada → mesmo caminho, mas só vale para a sessão que originou a requisição (logout+login rápido não desloga a sessão nova). Se a exclusão do Keychain falhar, o estado em memória é zerado de qualquer forma. 401 no login = "Usuário ou senha inválidos." Logout e 401 chamam `PurchaseAttempt.reset()`.

## Idempotência (compra)
Chave nasce na primeira tentativa e é reutilizada em 503, rede, 5xx e resposta ilegível (resultado incerto); botão vira "Tentar novamente". Chave nova após 201, mudança de carteira/valor ou erro definitivo. Duplo toque ignorado (ViewModel + `PurchaseAttempt`); `alreadyInFlight` e `superseded` (envio antigo após reset) são no-op: sem mensagem e sem reset. Após 201 o valor é limpo (o carteiraId permanece) para um novo toque não recobrar. A UI não afirma distinguir replay de primeira execução.
Limite: se o resultado for incerto e o usuário alterar o valor e depois voltar ao original, a chave é nova e pode haver compra duplicada real.

## Idempotência (crédito do RH)
**Conferir antes de creditar.** "Revisar crédito" abre uma folha com o valor, o identificador completo da carteira e o aviso de que crédito não tem estorno; só "Creditar R$ …" envia, e envia o que a folha mostra, mesmo que os campos mudem. "Cancelar" ou fechar a folha não envia nada. Limitação: com um crédito incerto pendente, um crédito diferente não passa pela folha; vale o alerta "O crédito anterior pode ter sido feito", que mostra o valor e só o final da carteira. Com um resultado incerto, "Tentar novamente" reenvia direto, com a mesma chave.

Mesma regra de reenvio, com a chave guardada por carteira e valor na memória da sessão (`HRViewModel`). Voltar a um crédito incerto, mesmo após enviar outro, reutiliza a chave dele. Enviar um crédito diferente com um incerto abre o alerta "O crédito anterior pode ter sido feito": **Voltar ao anterior** só preenche os campos, **Creditar mesmo assim** envia o que o alerta mostrou e **Cancelar** não envia. O aviso do crédito incerto continua na tela após o sucesso de outro.
Limite: sair da conta, perder a sessão ou fechar o app descarta as chaves.

## Textos de erro (pt-BR, sem detalhe técnico)
| Situação | Texto |
|---|---|
| Login 401 | Usuário ou senha inválidos. |
| Sessão (401) | Sua sessão expirou. Faça login novamente. |
| 403 | Você não tem permissão para realizar esta ação. |
| 404 (estorno) | Compra não encontrada. Verifique o ID informado. |
| 409 (estorno) | Esta compra já foi estornada. |
| 422 compra (A17) | Compra não permitida: saldo insuficiente ou categoria incompatível. |
| 422 crédito | `detail` do backend, que diz qual limite foi ultrapassado; vazio: Operação não permitida para os dados informados. |
| 422 estorno | `detail` do backend ("Somente lançamentos de compra podem ser estornados") |
| 409 (compra) | Conflito na requisição: esta tentativa já foi usada com outros dados. Inicie uma nova compra. |
| valor inválido/ambíguo | Use vírgula para centavos: 1.000,00 ou 1000 (ex.: "1.000" e "10.500" são ambíguos) |
| valor zero | O valor deve ser maior que zero. |
| falha ao guardar sessão | Não foi possível guardar a sessão com segurança. Tente de novo. |
| 503 | O sistema está ocupado no momento. Tente novamente. |
| rede | Não foi possível conectar ao servidor. Verifique sua conexão e tente novamente. |
| 5xx/decoding | Erro temporário no servidor… / Resposta inesperada do servidor… |

## Acessibilidade
Campos com rótulo visível (`LabeledField`); a ação principal (`PrimaryButton`) tem a largura toda e, desativada, diz o que falta. Dynamic Type nativo. Nos tamanhos de acessibilidade, linhas com valor ou botão ao lado do texto ficam empilhadas (`AdaptiveRow`). Valores em dinheiro usam `MoneyText`: uma linha só, que reduz a letra em vez de quebrar ou cortar, até o limite do tipo numérico (`Int64.max` centavos, R$ 92.233.720.368.547.758,07). Por padrão, a API aceita créditos de até R$ 10.000,00 e que não deixem o saldo acima de R$ 100.000,00; um estorno pode passar desse saldo. Dois textos corridos não podem reduzir a letra e ainda partem valores longos: o alerta de estorno e a frase do diagnóstico, que vem do servidor. No iPhone SE, com o maior texto, R$ 123.456,78 cabe inteiro e R$ 1.234.567,89 se parte. A partir de xxxLarge, o título das telas usa o formato compacto, que não corta. No RH e no caixa, o identificador completo da carteira aparece abaixo do campo.

**Cores de texto.** No tema claro, várias cores do sistema ficam abaixo de 4,5:1 sobre as listas. O app usa tons próprios em `TextColors.swift`: verde, laranja, vermelho, cinza secundário (`#5C5C61`) e a cor de ação de botões e links (`#0060C0` no claro e `#5EB0FF` no escuro, aplicada como `tint` na raiz). Botões preenchidos usam `#0060C0` com texto branco nos dois temas (`filledButton()`); o botão "Colar" do sistema recebe o mesmo fundo. No escuro, as demais valem as do sistema. `TextColorsTests` mede os tokens; o botão com fundo tingido ("Estornar") mediu 4,63 no claro e 4,56 no escuro, e "Colar" 6,11 no escuro. No botão destrutivo da tela ("Descartar"), a cor vai no rótulo, porque o `tint` não vale para `role: .destructive`. Continuam do sistema, e fora dos testes: o texto de exemplo dos campos, os botões desativados e os botões dos alertas. Em valores de `LabeledContent` o app usa a cor de texto principal.

**Listas e detalhe.** Listas mostram o final do identificador da carteira (`…0001`); o botão de copiar (44 × 44 pt) entrega o completo, e a conferência antes do envio, as confirmações e o recibo do RH o mostram inteiro. O recibo do caixa ("Compra registrada") não mostra a carteira. O extrato é agrupado por dia no fuso do aparelho e cada linha diz a carteira. Ícone informativo é neutro, nunca na cor de ação. O detalhe da tentativa abre com situação (ícone e texto), valor, local e data; carteira usada, categoria aceita e motivo vêm logo abaixo.

**Resposta do assistente.** Abaixo de cada resposta há a linha de origem, derivada só de `mode` e `realModelStages`; combinação desconhecida ou contraditória mostra "Origem não identificada". Resposta e erro são anunciados ao VoiceOver sem mover o foco (`Announcer`). O anúncio tem teste de unidade, mas não foi ouvido em aparelho.

**Busca com páginas restantes.** Quando a resposta traz `candidatesNextCursor`, a tela mostra **Continuar a busca**, que repete a pergunta e os filtros que abriram a busca, a partir do cursor. Uma consulta por toque; as opções já mostradas ficam e a contagem de consultas aparece. **Mudar a busca** volta aos campos preenchidos, e a busca seguinte começa do início: editar pergunta, valor ou data descarta o cursor. Falha temporária mantém o ponto e oferece **Tentar novamente**; 422 na continuação é tratado como cursor recusado e oferece **Buscar de novo**. No fim, sem nenhuma opção, vale a resposta do serviço; com opções já mostradas, o app diz que a busca terminou e as mantém.

**Data da compra.** Nos tamanhos de acessibilidade, o rótulo fica acima do seletor, e a letra do seletor para de crescer em `accessibility2`, para caber no iPhone SE.

Sem auditoria completa de VoiceOver nem teste em aparelho real (limite declarado). O iOS ainda corta, com letra grande, o texto dentro de campos de uma linha e o texto de exemplo da pergunta opcional.

## Mudança no saldo
Mensagens em `DiagnosisText.balanceErrorMessage`: as comuns falam de compra. Na resposta de várias linhas, só a primeira fica em destaque. Tipo de movimento desconhecido aparece como "Outro movimento", sem sinal. Identificadores: `collaborator.balanceChange`, `balanceChange.{progress,message,footer,unanswered,unsupported,error,askAgain}`, `statement.{incomplete,movement.<id>}`.

## Relato
Recusa 403 ou 404 (ambiente sem relatos, perfil, tentativa) encerra o envio: o texto fica na tela, sem "Enviar relato" e "Editar". Recusa 422 permite reescrever.

## Estorno
Ação financeira irreversível: botão "Estornar" (histórico, sessão e por ID) pede confirmação em alerta. Há um só estorno em andamento por vez em todo o caixa, enviado no máximo uma vez por toque. Após um 401, o app renova a sessão e pede um novo toque. Rede, 5xx e resposta ilegível: "Não foi possível confirmar o estorno. Atualize o histórico de vendas antes de tentar de novo."

## Configuração
`API_BASE_URL` via `APIConfiguration` (https obrigatório fora de Debug). Configuração inválida mostra tela de erro; nunca cai em localhost.

## Previews
`#Preview` com `MockBeneficiosAPI` em Login, Colaborador, Estabelecimento e RH.

## Limites
- Com o aparelho bloqueado o Keychain (`WhenUnlockedThisDeviceOnly`) não responde; o app só chama a API em primeiro plano.
- Se o resultado de uma compra for descartado por `superseded` (logout/401 durante o envio), a compra pode ter sido efetivada no servidor.
- `DateFormatter` pt-BR formatado só na exibição; nenhuma data é comparada por igualdade exata.
- Se `SessionStore.clear()` falhar (logout, 401 ou expiração), o app tenta de novo uma vez; se ainda falhar, grava ANTES de zerar a memória a marca persistente `session.purgePending` (UserDefaults, sem dado sensível), zera a sessão em memória e avisa: "Não foi possível apagar a sessão deste aparelho. Você foi desconectado; o acesso será removido assim que possível." Na próxima abertura, com a marca ativa o app tenta `clear()` de novo: se funcionar, remove a marca e vai ao login; se falhar, NÃO restaura a sessão (mesmo com token válido) e mantém a marca. Um novo login sobrescreve o token e remove a marca. Limite: o token pode permanecer no Keychain até uma limpeza bem-sucedida.
- Extrato e saldo usam geração: a resposta (ou erro) de uma chamada antiga, superada por um refresh/nova carga, é descartada. O estorno não tem noção de refresh. Respostas 401 de uma sessão anterior são ignoradas (guarda por userId + token).

## Identificadores de acessibilidade (XCUITest)
`login.{username,password,submit,error}`; `collaborator.{wallet.<CATEGORIA>,copy.<CATEGORIA>,loadMore}` (categoria como o backend envia, ex. `REFEICAO`); `merchant.{walletId,walletHelp,amount,amountHelp,submit,receipt,history.reverse.<id>,manual.id,manual.submit,sales}`; `sales.{reverse.<id>,reversed.<id>,loadMore,loading,empty,error,loadMoreError,reversalError}`; `hr.{walletId,walletFull,walletHelp,amount,amountHelp,submit,receipt}`; `root.logout`. Banners de erro com id único por tela: `login.error`, `hr.error`, `merchant.purchaseError`, `merchant.reversalError`, `collaborator.balancesError`, `collaborator.statementError`, `collaborator.loadMoreError`. Também: `confirmations.{error,empty}`, `diagnosis.origin`, `balanceChange.origin`, `alternatives.summary`, `collaborator.balance.<CATEGORIA>`, `collaborator.walletId.<CATEGORIA>`, `collaborator.statement.<id>`, `merchant.history.reversed.<id>` (linha "Estornada"). O botão do estorno por ID se chama "Estornar por ID" (distinto do "Estornar" do alerta). Ao submeter (Entrar/Cobrar/Creditar/Estornar por ID) o teclado é fechado.
- Reinstalar o app apaga o UserDefaults (inclusive a marca `purgePending`), mas o Keychain sobrevive: o token (sem a marca) volta a ser restaurado até expirar (TTL de 1 h).
- O iOS pode oferecer "Salvar senha?" no login (campos `.username`/`.password`, comportamento padrão do sistema, mantido por decisão do CTO).
