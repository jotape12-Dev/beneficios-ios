# Beneficios iOS

App iOS de ESTUDO (SwiftUI + módulo local `BeneficiosCore`) que consome a API de benefícios. Dados fictícios; **não é produção**. Documentação completa na Fase B.

## Regra de entrada monetária (`Money.parse`)
Vírgula é o separador decimal. Ponto só como milhar (grupos de exatamente 3 dígitos, primeiro grupo de 1–3 dígitos sem zero à esquerda). Ponto decimal só com 1–2 dígitos e sem vírgula. Ponto + exatamente 3 dígitos sem vírgula (`1.000`, `0.001`) é ambíguo e é rejeitado. `Money.format` é manual (sem Locale, espaço comum em vez de NBSP).
