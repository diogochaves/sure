# Pluggy: bugs e ideias de melhoria

Lista de trabalho da integração Pluggy, para os testes manuais com mais de uma
conexão. Nada daqui foi decidido. Cada item diz o problema, como resolver do
jeito do Sure (kit de provedores e padrões dos outros adapters) e o que
verificar antes.

Regras da casa: um item vira commit novo na branch do PR a que pertence
(`pluggy-core` → #6274, `pluggy-investments` → #6275, `pluggy-card-payment` →
#6302), com cherry-pick para as outras e para `pluggy`, sem push até o Diogo
liberar. O que não cabe num PR aberto vira PR novo depois que esses entrarem.

## 1. Bug: parcelas futuras somam ao saldo passado do cartão

**PR:** #6274 (core). **Prioridade:** alta.

O saldo de cartão que a Pluggy informa é o limite usado. Ele já inclui as
parcelas cobradas nas faturas dos próximos meses. Essas parcelas vêm como
transações datadas no mês da fatura delas, mesmo sem `dateTo`, e nós as
importamos como lançamentos agendados (não pendentes, porque já têm
`billPostDate`).

O `Balance::ReverseCalculator` parte da âncora de hoje e volta no tempo, e
lançamentos com data futura não entram no cálculo
(`Balance::ForwardCalculator#calc_end_date`). Como a âncora é o saldo cheio da
Pluggy, todo dia passado fica devendo também as parcelas futuras, e nenhuma
fatura paga fecha em zero.

Medido no live em 2026-12-09, Nubank Ultravioleta:

| | Valor |
|---|---|
| Saldo da Pluggy (âncora de hoje) | R$ 5.181,36 |
| Lançamentos com data futura (47, até 2027-08-23) | R$ 2.922,31 |
| Devido até hoje | R$ 2.259,05 |

**Como resolver:** em `PluggyAccount::Processor#upsert_balance`, para cartão,
ancorar o saldo da Pluggy menos a soma líquida (cobranças menos créditos) dos
lançamentos do snapshot datados depois de hoje que não estão pendentes. Os
lançamentos futuros continuam importados, como agendados, e cada um entra no
saldo quando chega a data dele. Não importá-los até a data (outra saída
possível) esconderia do usuário as parcelas que ele já sabe que vêm.

**Cuidados:**
- Usar o mesmo valor que o lançamento recebe (`amountInAccountCurrency` em
  compra no exterior) e a mesma regra de sinal do processor.
- "Hoje" é o dia da família (`Time.zone`), o mesmo que `parse_date` usa.
- Teste: cartão com uma parcela futura e um estorno futuro, com âncora e
  histórico conferidos.
- Depois do deploy, conferir que o histórico do Ultravioleta fecha as faturas
  pagas.

## 2. Avisar de conexão parada e de consentimento perto de vencer

**PR:** #6274 ou PR novo. **Prioridade:** média.

Hoje só tratamos o consentimento já vencido (`PluggyItem.attention_reason`).
Faltam dois casos:

- **Conexão parada.** Uma conexão do Meu Pluggy pode parar de atualizar e
  continuar respondendo `UPDATED`. O sinal é `lastUpdatedAt` antigo (mais de
  3 dias, por exemplo). O Sure não tem como forçar a atualização, então o
  usuário precisa saber que os dados pararam.
- **Consentimento vencendo.** `consentExpiresAt` a menos de 14 dias. Quando
  vence, a Pluggy devolve listas vazias e não erro, então avisar antes evita
  um buraco nos dados.

**Como resolver:** um estado de aviso, não `requires_update`, porque os dados
ainda chegam. Seguir o que o kit já mostra para o status da conexão e o padrão
do Enable Banking com `session_expires_at`. Registrar no `DebugLogEntry` só
quando o aviso aparece pela primeira vez, não em toda sync. Textos em `t()`,
com pt-BR.

**Verificar:** qual o intervalo normal de `lastUpdatedAt` nas conexões do
live (Meu Pluggy atualiza mais ou menos uma vez por dia), para escolher o
limite.

## 3. Reaplicação automática de renda fixa

**PR:** #6275 (investments). **Prioridade:** média.

Quando um CDB vence e o banco reaplica no mesmo dia, a Pluggy manda um SELL da
posição antiga e um BUY de outra posição, com o mesmo valor líquido. Hoje
lançamos uma retirada e um aporte na conta de investimentos que nunca casam
com nada na conta corrente e ficam como transferências sem par.

**Como resolver:** detectar o par (mesmo dia, posições diferentes, BUY igual
ao `netAmount` do SELL) no `ActivitiesProcessor`. Manter os trades, que
reconstroem o histórico das posições. Não lançar o par de caixa, ou lançá-lo
como `funds_movement` interno que se anula. Rodar a detecção sobre o histórico
lido inteiro, não só a janela.

**Cuidado:** um resgate de verdade seguido de uma aplicação de mesmo valor no
mesmo dia seria lido como reaplicação. É raro, e o efeito é só não sugerir
transferência para os dois.

**Verificar:** se há reaplicações nos dados do live (Nubank, C6) antes de
implementar.

## 4. Aplicação que a Pluggy não manda

**PR:** #6275 (investments). **Prioridade:** média.

Algumas posições de renda fixa (visto no Nubank) vêm sem nenhum BUY no
histórico, embora tragam `purchaseDate` ou `issueDate` e o valor aplicado
(`amountOriginal`). Sem o BUY, o histórico da posição começa na primeira sync
e o aporte não aparece para casar com a saída da conta corrente.

**Como resolver:** quando o histórico da posição foi lido inteiro e não tem
BUY, criar um a partir da posição, com external id próprio
(`synthetic-<investment id>`) e marca em `extra["pluggy"]`. Se o BUY real
chegar depois, ele assume o lugar do sintético e herda edições e
transferência. Ver como isso conversa com o `FixedIncomePricer`, que já lê
`amountOriginal` e `issueDate`.

**Verificar:** quantas posições do live estão sem BUY (Nubank e Itaú, que já
sabemos reportar menos movimentos).

## 5. Classificar pelo código de categoria da Pluggy

**PR:** #6302 (card payment) e #6274. **Prioridade:** média.

O `PluggyAccount::CardPayment` compara o texto em inglês da categoria
(`"Credit card payment"`). O `categoryId` é estável e mais preciso:

- `05100000`: pagamento de fatura de cartão.
- `04xxxxxx`: transferência entre contas do mesmo titular.
- `03xxxxxx`, menos `0306xxxx` (juros e dividendos, que são receita):
  aplicação e resgate de investimento.

**Como resolver:** trocar a comparação de texto pelo código no `CardPayment`.
Para transferência e investimento, seguir o Up (`kind: funds_movement` em
movimento interno) e o Brex (`cc_payment`): marcar o `kind` pelo código, de
modo que uma transferência sem par no Sure (conta de outro banco não
conectado) já fique fora do orçamento. O `Family#auto_match_transfers!`
continua pareando quando a outra ponta existe, e a sugestão só vale depois de
confirmada.

**Cuidado:** não marcar `investment_contribution` só pelo código, porque esse
kind conta como despesa no orçamento conforme a preferência do usuário. Ver
qual kind os outros adapters dão a aplicações sem par.

## 6. Sugerir categoria a partir da Pluggy

**PR novo.** **Prioridade:** baixa.

Hoje não sugerimos categoria nenhuma; só guardamos a da Pluggy em
`extra["pluggy"]["category"]`.

**Como resolver:** seguir Monobank e Redbark: um
`PluggyAccount::Transactions::CategoryTaxonomy` que liga os grupos da Pluggy
(dois primeiros dígitos do `categoryId`) às categorias padrão do Sure, e um
`CategoryMatcher` com `Transactions::LocaleAwareCategoryMatching`, que compara
com os nomes no idioma da família. Respeitar `enable_category_matcher` e
incluir `PluggyAccount` em `Account::Linkable::CATEGORY_MATCHER_PROVIDER_TYPES`.
Nada de categoria nos itens do ponto 5. Isso é melhor que casar o nome do
grupo em português por igualdade, que só funciona quando o usuário criou a
categoria com o nome exato da Pluggy.

## 7. Estabelecimento, contraparte e parcela

**PR novo.** **Prioridade:** baixa.

- **Estabelecimento.** Quando a Pluggy manda `merchant`, criar o
  `ProviderMerchant` com `import_adapter.find_or_create_merchant`, como o
  Plaid. O CNPJ do estabelecimento, quando vier, é um bom
  `provider_merchant_id`.
- **Contraparte de Pix e TED.** `paymentData.payer` e `paymentData.receiver`
  trazem o nome de quem pagou ou recebeu. Muitas vezes é pessoa física, então
  não vira merchant: guardar em `extra["pluggy"]`, onde regras podem usá-lo.
- **Parcela.** `creditCardMetadata.installmentNumber` e `totalInstallments`
  em `extra["pluggy"]["installment"]` (`3/10`), e talvez no nome. Hoje o nome
  é só o texto do banco.

Não fazer limpeza de nomes com listas fixas de lojas e frases em português no
código: isso é papel das regras e da IA do Sure.

## 8. Pequenos

- **Segredo vencido.** O segredo do cliente Pluggy vence em 180 dias. O
  `/auth` responde `CLIENT_SECRET_EXPIRED`; mostrar uma mensagem própria
  ("gere um novo segredo no painel da Pluggy") em vez de "credenciais
  inválidas".
- **Centavos.** A Pluggy manda floats como `55.900000000001`. Arredondar a
  duas casas ao ler valores em `PluggyAccount::DataHelpers#parse_decimal`.
- **Sinal pelo `type`.** Hoje o sinal vem do tipo de conta (cartão mantém,
  banco inverte). Ler a direção de `type` (`DEBIT`/`CREDIT`) com o valor
  absoluto é mais robusto. Verificar no live se algum lançamento tem sinal e
  `type` em desacordo antes de mudar.
