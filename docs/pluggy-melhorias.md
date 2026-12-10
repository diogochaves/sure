# Pluggy: bugs e ideias de melhoria

Lista de trabalho da integração Pluggy, para os testes manuais com mais de uma
conexão. Cada item diz o problema, o desenho no padrão do Sure (kit de
provedores e o que os outros adapters já fazem), os arquivos, os testes que
servem de modelo e o que conferir antes. As referências `arquivo:linha` são da
`main` em `e4024fe86` (2026-12-09), salvo quando dizem "nosso".

Regras da casa: cada item vira commit novo na branch do PR a que pertence
(`pluggy-core` → #6274, `pluggy-investments` → #6275, `pluggy-card-payment` →
#6302), com cherry-pick para as outras, para `chaves` (a branch pessoal, que vai
para o deploy) e para `pluggy` (a de integração: `main` + todas as PRs da Pluggy,
para quem testa). Push só quando o Diogo liberar. Os PRs estão em draft até essa rodada terminar. O que não cabe num PR
aberto vira PR novo depois.

**Decidido em 2026-12-10 (Diogo), depois da fila:** aceitos os três desvios (item 4 sem registro de
"lido inteiro"; item 6 só para linha sem categoria; item 7 com `merchant` ainda string e o hash em
`merchant_details`); as mensagens de commit ficam como estão; push de tudo; deploy da fila com a sugestão de
categoria do item 6 **desligada nas contas Pluggy dele** (toggle `enable_category_matcher`), porque a árvore
dele é mais fina que a da Pluggy e a IA só categoriza linha sem categoria. Achados: upstream#305 `keep`,
#306 `drop`.

**Divisão dos PRs novos (Diogo, 2026-12-10, à tarde):** dois, não quatro. Faturas (item 12) entram no #6302,
que vira o PR do cartão; empréstimos ficam num PR próprio (sem empréstimo real para testar, fora do #6275);
categorias (item 6) e estabelecimentos (item 7) viram um PR só, branch `pluggy-enrichment`. A `main`
67f185443 entrou nas três branches dos PRs, na `pluggy` e, pelas bases, nas outras.

Ordem sugerida: 0, 1, 2, 5, 8, 3, 4, 6, 7. Antes deles, os pontos do JJ nos PRs
(feito: o do #6302).

## 0. Trazer a `main` para as branches

**Feito em 2026-12-09** nas três branches dos PRs (merge, não rebase): sem
conflitos, suíte inteira verde (só a `ReleaseWorkflowTest`, que falha nesta
máquina pelo `tag.gpgSign`), rubocop limpo nos arquivos da Pluggy.

**Merge da `main` na `chaves`: trocado por extração (2026-12-10).** Tentado e abortado: 40
conflitos, 39 no pipeline de IA (o fork carrega o `refactor/ai-plumbing` solto e features em cima dele;
a `main` recebeu isso espremido no #6123, com as 19 migrações consolidadas no #6165). Decidido com o
Diogo: extrair o código próprio do fork em branches sobre a `main` e montar uma `chaves-nova`
(prompt em `gestao/.local/sure/prompt-extrair-fork.md`).

**Resolvido na reconstrução da `chaves` (2026-12-10):** o f713c6f3e fez o `indexed_accounts` do kit
receber `accountable_type` (`provider_item/account_flow.rb:508`) e filtrar as contas pelo tipo ao vincular
(`:195`, `:240`). A sobrescrita sem argumento do nosso commit só do fork 0ee21f930, que quebraria com
`ArgumentError`, não entrou na `chaves` reconstruída: o filtro por tipo agora é o do kit.

Outras mudanças da `main` que tocam o kit: 14b20116b fez
`CardComponent.whole_connection_visible?` virar método de classe (entrou sem
conflito), e e0d09863f tirou `variant: :classic` (não usamos).

## 1. Bug: parcelas futuras somam ao saldo passado do cartão

**PR:** #6274 (core). **Prioridade:** alta. **Feito em 2026-12-09**, enviado e
no ar (imagem 6069d57f4).

Commits: `pluggy-core` d80c2eebc; `pluggy-investments` 820e6abd8;
`pluggy-card-payment` 5291c3526; `chaves` 5ea6e4ba0; `pluggy` pelo
merge da `pluggy-investments`. Suíte inteira verde nas cinco.

Ensaio na cópia do live (2026-12-09): depois de apagar os 8 pontos de
conferência do Ultravioleta e sincronizar, a âncora ficou em R$ 2.259,05, o
projetado em R$ 5.181,36, e o saldo no fechamento de cada fatura (dia 1º) bate
com o pagamento seguinte. Antes da correção, a diferença era de ≈ R$ 3 mil.
Situação:

- **Deploy (feito em 2026-12-09):** a limpeza
  (`~/code/prumo/gestao/.local/sure/limpa-conferencias-ultravioleta.rb`) apagou
  os 8 pontos de conferência. Depois da sync, a foto do live ficou igual à do
  ensaio: saldo de R$ 2.259,05 e projetado de R$ 5.181,36.
- **Resíduo de ≈ R$ 29:** no fechamento (dia 1º, conferido), o saldo fica
  ≈ R$ 29,24 acima da fatura paga desde 12/2025; antes, entre 6 e 29. É um
  deslocamento constante, então vem da âncora de hoje, não de um lançamento.
  O mais provável (subagente, 2026-12-09): o saldo da Pluggy já conta compras
  que o feed de transações ainda não mandou (os lançamentos chegam 1 a 2 dias
  depois da data; nada depois de 05/12 tinha entrado), mais uma linha de
  06/12 que a Pluggy deixou de mandar e o reconciler apagou em 08/12
  (`f25860c9-9838-4d52-af43-a3a37bb89106`). Descartados: duplicatas, as
  Amazon 3/4 e 4/4 excluídas, pares de IOF, estornos, linhas futuras (somam
  exatamente 2.922,31) e pendentes. **Conferir:** se o resíduo cai para ≈ 0
  quando as compras de 06 a 09/12 forem importadas. Se não cair, ancorar o
  histórico no total de cada fatura fechada (`/bills?accountId=`) e deixar o
  saldo de hoje só para os dias depois do último fechamento.

O saldo de cartão que a Pluggy informa é o limite usado. Ele já inclui as
parcelas cobradas nas faturas dos próximos meses. A Pluggy devolve essas
parcelas como transações datadas no mês da fatura delas, mesmo sem `dateTo`, e
nós as importamos como lançamentos agendados (não pendentes, porque já têm
`billPostDate`).

Medido no live em 2026-12-09, Nubank Ultravioleta:

| | Valor |
|---|---|
| Saldo da Pluggy (âncora de hoje) | R$ 5.181,36 |
| Lançamentos com data futura (47, até 2027-08-23) | R$ 2.922,31 |
| Devido até hoje | R$ 2.259,05 |

**Como o Sure trata lançamentos futuros:**
- `Entry#scheduled?` é `date > Date.current` (`entry.rb:568`). O cálculo de
  saldo os deixa de fora: `Balance::SyncCache` os descarta (`sync_cache.rb:125`),
  `ForwardCalculator#calc_end_date` para em hoje (`forward_calculator.rb:141`)
  e o `Materializer` ignora linhas de saldo futuras (`materializer.rb:178`).
- O `ReverseCalculator` volta no tempo a partir da âncora
  (`reverse_calculator.rb:5-17`), então a âncora precisa ser o saldo do fim do
  próprio dia.
- `Account#projected_balance_money` (`account.rb:68-84, 1039-1071`) soma o
  saldo aos lançamentos agendados para o valor "projetado" do gráfico. Hoje
  ele conta as parcelas duas vezes.
- Orçamento, demonstrativo e relatórios já deixam agendados de fora
  (`excluding_scheduled`). Nada a mudar lá.

Nenhum outro adapter recebe linhas futuras do provedor, e a `main` não tem
mecanismo que tire agendados de um saldo de provedor. A subtração é nossa.

**Desenho:** em `PluggyAccount::Processor`, seguindo o ajuste de pendentes do
Enable Banking (`enable_banking_item/importer.rb:504-541`,
`enable_banking_account/processor.rb:22-87`):

1. **Ancorar depois das transações.** Plaid (`plaid_account/processor.rb:19-29,
   118-140`), Redbark e Enable Banking importam primeiro e depois chamam
   `set_current_balance(…, reuse_explained_anchor: transactions_ok)`. O nosso
   ancora antes (nosso `processor.rb:27-28`) e não passa esse argumento.
2. **Somar as parcelas futuras a partir do snapshot, não do banco.**
   `scheduled_entries_total_money` contaria também lançamentos futuros
   digitados à mão. Usar o mesmo valor e sinal que o lançamento recebe
   (`parse_transaction_amount` e `foreign_operation` do processor), sem copiar
   a regra, e pular as pendentes. Sem snapshot, não gravar âncora nenhuma em
   vez de gravar o saldo cheio.
3. **Âncoras antigas.** As âncoras de syncs anteriores viraram pontos de
   conferência (`current_balance_manager.rb:178-191`) com o saldo inflado, e o
   cálculo reinicia nelas. Conferir `valuations` de reconciliação do
   Ultravioleta no live e decidir se a correção as recalcula ou se elas saem
   com a próxima sync.

Os lançamentos futuros continuam importados: o usuário vê as parcelas que já
sabe que vêm, e cada uma entra no saldo na data dela, na sync seguinte.

**Testes de modelo:** `test/models/enable_banking_item/importer_pending_balance_test.rb`,
`test/models/account_test.rb:1078-1175`,
`test/models/balance/forward_calculator_test.rb:89`,
`test/models/balance/materializer_test.rb:175`,
`test/models/plaid_account/processor_test.rb`. Um bom teste: depois da sync,
o projetado é igual ao saldo da Pluggy, e o saldo de hoje é ele menos as
parcelas.

**Conferir depois do deploy:** o histórico do Ultravioleta fecha as faturas
pagas, e o projetado do gráfico é R$ 5.181,36.

## 2. Avisar de conexão parada e de consentimento perto de vencer

**PR:** #6274 (core). **Prioridade:** média. **Feito em 2026-12-09**, só local,
sem push.

Commits: `pluggy-core` e1ea06be2; `pluggy-investments` d288519f2;
`pluggy-card-payment` f2453e924; `chaves` 270c0338d; `pluggy` 3e6a28116
(merge). A migração (`20261209120000`) só acrescenta duas colunas a
`pluggy_items`, sem dados. Os valores entram na primeira sync depois do
deploy.

Como ficou: `PluggyItem#connection_warning` (consentimento a 14 dias ou
menos, banco sem atualização há 3 dias ou mais; `requires_update` tem
precedência). O aviso aparece na linha de atenção do card, nos detalhes de
saúde da sync e em Configurações → Bank sync (`pluggy_summary`, que agora
também mostra quando uma conexão Pluggy precisa do usuário). O log registra
o aviso e o `requires_update` só quando começam.

No live em 2026-12-09 (`pluggy-check.sh`): as quatro conexões estavam
`UPDATED`, com a última atualização do banco entre 14 h e 23 h antes, e
consentimento até 11/05/2027. O limite de 3 dias vale até haver histórico
nas colunas novas.

Hoje só tratamos o consentimento já vencido, e `LOGIN_ERROR`,
`WAITING_USER_INPUT` e as execuções que pedem o usuário
(`PluggyItem.attention_reason`). Faltam:

- **Conexão parada.** Uma conexão do Meu Pluggy pode parar de atualizar e
  continuar respondendo `UPDATED`. O sinal é `lastUpdatedAt` antigo. O Sure
  não consegue forçar a atualização.
- **Consentimento vencendo.** `consentExpiresAt` a menos de 14 dias. Vencido,
  a Pluggy devolve listas vazias, não erro.

São avisos: os dados ainda chegam, então não viram `requires_update`, não
impedem a limpeza de contas e não mudam o status da conexão.

**Como o kit mostra isso:** não há estado "parado" ou "vencendo"; os itens são
`good` ou `requires_update`. Avisos não fatais vão nas estatísticas da sync,
via `SyncStats::Collector#collect_data_quality_stats(sync, warnings:, details:)`
(`concerns/sync_stats/collector.rb:174-190`), e o `ProviderSyncSummary` os
mostra em "Health" (`provider_sync_summary.rb:236-252`), com textos em
`provider_warnings.*`. A lista em Configurações → Bank sync vem de
`SettingsHelper#provider_summary` (`settings_helper.rb:56-75`), onde `:warn`
conta como "precisa de atenção". A Pluggy cai no resumo genérico, e uma
conexão Pluggy que precisa de atualização aparece como ok lá hoje.

**Quem já faz:**
- **TrueLayer, o modelo mais próximo:** coluna `consent_expires_at`,
  `consent_expiring_soon?(within: 14.days)` (`truelayer_item.rb:59`), aviso no
  card com botão de reconectar (`_truelayer_item.html.erb:48-60`) e no painel,
  e resumo próprio em Configurações (`settings_helper.rb:241-266`).
- **Enable Banking:** `session_expires_at`, aviso em Configurações e no painel
  a menos de 7 dias (`settings_helper.rb:189-223`).
- **SimpleFIN:** `stale_sync_status` calculado na hora (`simplefin_item.rb:393-441`),
  mais de 3 dias sem sync ou 14 sem transação nova.

**Desenho:**
- **Guardar:** duas colunas `datetime` em `pluggy_items`,
  `consent_expires_at` e `upstream_updated_at` (de `lastUpdatedAt`), gravadas
  pelo importer depois do `get_item`. Hoje o payload do item não é guardado.
- **Calcular no modelo, na hora**, como TrueLayer e SimpleFIN:
  `consent_expiring_soon?` (14 dias), `upstream_stale?` e
  `connection_warning`, que devolve um dos dois ou nil. `requires_update` tem
  precedência.
- **Mostrar:**
  - no card, a linha `attention` cai para `connection_warning` quando não há
    `requires_update`, com `pluggy_items.pluggy_item.warnings.*`;
  - no resumo da sync, um `PluggyItem::Syncer#perform_sync` que chama `super`
    e depois `collect_data_quality_stats` com `provider_warnings.pluggy_*`. O
    hook `collect_processing_warnings` não serve porque só roda com contas
    ligadas;
  - em Configurações, um `pluggy_summary` no molde do `truelayer_summary`,
    reusando `meta.reconsent_needed` e `meta.reconsent_required`, mais um
    `meta.no_recent_bank_update`.
- **Registrar uma vez:** nenhum adapter faz isso hoje. Pôr um `code` em cada
  aviso e só chamar `DebugLogEntry.capture` quando a sync anterior não tinha
  esse código. Aproveitar e registrar o `requires_update` só quando o status
  muda (`saved_change_to_status?`), não em toda sync como hoje (nosso
  `importer.rb:122-140`).
- Textos em en e pt-BR.

**Testes de modelo:** `test/helpers/settings_helper_test.rb:102-150`,
`test/models/truelayer_item_test.rb:77-120`,
`test/models/lunchflow_item/lifecycle_test.rb:13-19`, o nosso
`test/models/pluggy_item/importer_test.rb:53-95` e
`test/components/provider_item/card_component_test.rb`.

**Conferir antes:** o intervalo normal de `lastUpdatedAt` nas conexões do
live, para escolher o limite (3 dias é o ponto de partida).

## 3. Reaplicação automática de renda fixa

**PR:** #6275 (investments). **Prioridade:** média. **Feito em 2026-12-10**
(sessão autônoma), sem push: `pluggy-investments` 6765ba579, cherry-pick na
`chaves`, merge na `pluggy` e na `pluggy-loans`.

- Como desenhado: par só de renda fixa, posição vendida zerada
  (`TOTAL_WITHDRAWAL`, quantidade ou saldo zero), mesmo dia e moeda, até
  R$ 0,01, um para um. O BUY leva o rótulo "Reinvestment". O caixa de syncs
  anteriores é apagado, salvo com nota, trava, tag, divisão ou qualquer
  transferência (até sugerida).
- **Conferido antes (cópia do live, 2026-12-10):** nenhum candidato no
  payload em janela (só 2 movimentos). **Mas a releitura completa do ensaio
  acha um:** a reaplicação Nubank de 2025-11-01 (SELL 70230e75 de
  R$ 5.342,56 do CDB vencido → BUY 3d0f5ed4 no CDB novo; sem saída na conta,
  então é reaplicação de verdade).
- **Defeito achado no ensaio e corrigido** (`pluggy-investments` d47e1e292,
  `chaves` 9b92c4243): a retirada do SELL tinha a categoria travada (editada
  em 2026-12-07) e ficava, enquanto o aporte do BUY era apagado; a conta
  ficava R$ 5.342,56 acima em todo dia anterior. O par agora é tudo ou nada:
  caixa trabalhado em qualquer lado mantém os dois. No live, nada muda.
- Ensaio completo: `gestao/.local/sure/ensaio-fila-pluggy.md`.

Quando um CDB vence e o banco reaplica no mesmo dia, a Pluggy manda um SELL da
posição antiga e um BUY de outra, com o mesmo valor. Hoje lançamos uma
retirada e um aporte na conta de investimentos que nunca casam com nada no
banco.

**Como os outros fazem:** quem tem caixa próprio (Plaid, SnapTrade, Questrade)
lança reinvestimento como trade "Reinvestment", que o `FlowClassifier` trata
como interno (`portfolio/flow_classifier.rb:72-81`). Entre as contas sem
caixa, como a nossa, o Sharesight soma os dois lados num movimento só e não
lança contrapartida quando ele dá zero (`sharesight/cash_router.rb:62`). É o
padrão a seguir.

**Desenho** (no `ActivitiesProcessor`):
- **Parear:** o líquido do SELL com o bruto do BUY, mesmo dia e moeda,
  posições diferentes, diferença de até R$ 0,01, um para um, e só quando cada
  lado é o único candidato do outro (regra do Redbark). Para cortar falsos
  positivos: só renda fixa, e a posição vendida zerada.
- **Lançar:** manter os dois trades e não chamar `import_cash` para o par. O
  BUY pode ganhar o rótulo "Reinvestment".
- **Rodar sobre o payload inteiro de cada sync**, não só a janela.
- **Limpar** a retirada e o aporte que syncs anteriores já lançaram para o
  par, salvo se protegidos ou em transferência.
- **Não** lançar o par como `funds_movement`: assim ele ainda seria casado
  automaticamente com a conta corrente.

**Risco:** um resgate de verdade e uma aplicação de mesmo valor no mesmo dia
seriam lidos como reaplicação. Com as restrições acima é raro, e o efeito é só
não sugerir transferência para eles.

**Testes de modelo:** `test/models/sharesight/cash_router_test.rb:84,160` e os
nossos testes do `ActivitiesProcessor`.

**Conferir antes:** se há reaplicações nos dados do live (Nubank, C6).

## 4. Aplicação que a Pluggy não manda

**PR:** #6275 (investments). **Prioridade:** média.

**Feito em 2026-12-10** (sessão autônoma), sem push: `pluggy-investments`
03c989d50 (`cost_basis` + helper `reported_purchase` comum com o pricer) e
8aa0c0f08 (sintético); cherry-pick na `chaves`, merge na `pluggy` e na
`pluggy-loans`.

- **Desvio do desenho (decisão para o Diogo):** não criei registro novo de
  "histórico lido inteiro" (seria coluna/migração). Uso o que já existe:
  `activities_fetch_pending?` (o snapshot desta sync foi lido inteiro) mais
  "nenhum trade da Pluggy no banco para o título". Toda posição nova é lida
  inteira na primeira sync, então um BUY que existiu já virou trade; o
  payload em janela não esconde nada. Se quiser o registro explícito, é uma
  coluna em `pluggy_accounts`.
- O pricer agora cai no `issueDate` quando não há `purchaseDate`.
- **Conferido antes (cópia do live, 2026-12-10):** o payload só tem 2
  movimentos, mas o banco tem 34 trades da Pluggy de leituras completas
  antigas. Sem BUY nenhum: o Tesouro Prefixado com Juros Semestrais do Nubank
  (2,73 unidades, R$ 2.995,87 aplicados em 2019-04-18) e duas posições
  zeradas (`amountOriginal` 0, puladas; uma tem SELL). **No live, o item
  cria um BUY sintético** (aporte de R$ 2.995,87 em 2019-04-18). A família
  tem `investment_contributions_as_spending = false`, então o orçamento não
  muda; o histórico de saldo do Tesouro antes da compra muda.

Algumas posições de renda fixa (visto no Nubank) vêm sem nenhum BUY no
histórico, embora tragam `purchaseDate` ou `issueDate` e o valor aplicado
(`amountOriginal`). Sem o BUY, o aporte não aparece para casar com a saída da
conta corrente.

**Como os outros fazem:** nenhum adapter cria trade de abertura, e não há
helper para isso. O cálculo reverso leva as unidades de hoje até
`account.start_date` (`account.rb:880`), e as unidades que nenhum trade
explica viram um lote de abertura custeado pelo `cost_basis` da posição
(`holding/materializer.rb:66-75, 155-160`). Para trocar um lançamento
provisório pelo real mantendo edições e transferência, o padrão é trocar o
`external_id`: `TransactionIdRotation#rekey_entries!` do SimpleFIN
(`simplefin_account/transaction_id_rotation.rb:38-50`).

**Desenho:**
- **Saber o que foi lido inteiro.** O importer passa a registrar quais
  investimentos tiveram o histórico lido inteiro nesta sync. Hoje isso só se
  deduz de `date_from.nil?` (nosso `importer.rb:232`), e o payload é
  substituído a cada sync.
- **Quando criar:** só renda fixa, histórico lido inteiro, nenhum BUY e nenhum
  trade da Pluggy para o título. Data de `purchaseDate` (ou `issueDate`),
  `amountOriginal` maior que zero.
- **Primeira versão:** pular posições com qualquer SELL ou amortização no
  histórico, para não ficar com unidades negativas antes da compra.
- **Como lançar:** pelo `import_buy` que já temos, com ids `synthetic-<id>` e
  `synthetic-<id>:in` e `extra["pluggy"]["synthetic"]` no trade e no caixa.
- **Quando o BUY real chegar:** trocar o `external_id` dos dois lançamentos
  para o id real e então importar normalmente. Só o primeiro BUY real assume
  o lugar. Não mudar o valor de um caixa já ligado a transferência: registrar
  no log.
- **Cuidado:** o `import_trade` não protege o trade como o `import_transaction`
  protege a transação. Ele reescreve quantidade, preço, valor e data em toda
  sync (`provider_import_adapter.rb:760-763`).
- **`FixedIncomePricer`:** ele usa o preço de compra só quando o título não
  tem trades (nosso `fixed_income_pricer.rb:62-75`). Um trade sintético com a
  mesma data e preço dá o mesmo ponto de partida: os dois devem usar um helper
  comum.

**Correção pequena à parte:** o `HoldingsProcessor` nunca passa `cost_basis:`
(nosso `holdings_processor.rb:125`). Passar `amountOriginal / quantity` dá
custo ao lote de abertura das posições sem histórico, mesmo sem o sintético.

**Testes de modelo:** `test/models/sharesight/processor_test.rb:197,292,309`,
`test/models/simplefin_item/importer_rotated_ids_test.rb:65`,
`test/models/account/provider_import_adapter_test.rb`, e os nossos testes do
`ActivitiesProcessor` e do pricer.

**Conferir antes:** quantas posições do live estão sem BUY (Nubank e Itaú).

## 5. Classificar pelo código de categoria da Pluggy

**PRs:** #6302 (card payment) e #6274. **Prioridade:** média. **Feito em
2026-12-09**, no ar (imagem 00427c87c), sem push.

Commits: `pluggy-core` 325fb8007 (kind e `category_id`) + d0889d609
(guia: itens 1, 2 e 5); `pluggy-card-payment` 1b3e4ebb8 (`CardPayment` pelo
código); cherry-picks na `pluggy-investments`, na `chaves` e na `pluggy`.

Conferido em `GET /categories` (130 categorias; a tabela do relatório D bate).
Ficou: `04` e `03` viram `funds_movement`, menos `0401` (saque, que é gasto) e
`0306` (juros e dividendos, que são receita). `05060000` ("Transfer - Internal")
**não** entra: no Itaú são as entradas de pró-labore da Enfoque e o aluguel
da GRPQA, que são receita. Sem `cc_payment` na entrada do cartão (opção B):
os 19 pagamentos de fatura do live já estavam casados e confirmados.

**Sem releitura do histórico.** Uma releitura completa na cópia mudaria só 10
tipos (aplicações "Investments" saindo do Nubank e do Itaú, entre 12/2025 e
08/2026, que continuam contando como gasto), mas reescreveria a data de 99
lançamentos do Ultravioleta e pioraria o fechamento das faturas, de ≈ 29 para
−2.578 a +111 entre 12/2025 e 11/2026. Como a primeira sync de uma conexão
nova também lê tudo, isso precisa ser entendido antes do push: ver o item 11.

O `categoryId` da Pluggy tem 8 dígitos; os dois primeiros são o grupo. Os que
importam aqui:

- `05100000`: pagamento de fatura de cartão;
- `04xxxxxx`: transferência entre contas do mesmo titular;
- `03xxxxxx`, menos `0306xxxx`: aplicação e resgate de investimento;
- `0306xxxx`: juros e dividendos, que são receita.

Hoje o `CardPayment` compara o texto em inglês da categoria (nosso
`card_payment.rb:16, 37-44`), e o `extra["pluggy"]` não guarda o `categoryId`
(nosso `processor.rb:152-161`).

**Como os outros fazem:** o adapter passa `kind:` ao `import_transaction`
como sugestão (`provider_import_adapter.rb:260-299`). Regras de rótulo e de
empréstimo e uma transferência confirmada vencem a sugestão. Linhas editadas
pelo usuário, travadas ou excluídas não são tocadas (`:74-118`), e passar nil
nunca desfaz um kind anterior. O Up marca `funds_movement` quando há conta de
contrapartida (`up_entry/processor.rb:127-133`), e o Brex marca `cc_payment` só
na entrada do cartão (`brex_entry/processor.rb:89`). O casamento automático
não filtra por kind (`auto_transfer_matchable.rb:568-640`), e o
`Transfer#confirm!` define os kinds finais (`transfer.rb:225`). O único efeito
de marcar antes é que a dica "Transferência?" pula essas linhas (`:245`); o
diálogo manual continua mostrando.

**Desenho:**
- Guardar `category_id` no `extra["pluggy"]`.
- `CardPayment` casa por `05100000`, com o texto em inglês como reserva para
  linhas antigas que a Pluggy não manda mais.
- `04xxxxxx` e `03xxxxxx` (menos `0306`) passam `kind: "funds_movement"`.
  Uma transferência sem contrapartida no Sure (conta de outro banco) já fica
  fora do orçamento. Com contrapartida, casar e confirmar continua funcionando
  e o `confirm!` dá o kind final.
- **Não** usar `investment_contribution` só pelo código: sem categoria, ele cai
  em "Sem categoria", e conta ou não como gasto conforme a preferência da
  família. Quando a conta de investimento está no Sure, casar e confirmar já
  dá esse kind respeitando a preferência.
- **Não** marcar `cc_payment` na saída da conta corrente: ela pode pagar um
  cartão que não está no Sure.
- Opcional, como o Brex: `cc_payment` na entrada do cartão. Acaba com o
  "conta como receita até confirmar" (nosso `docs/providers/pluggy.md:156`),
  mas o `CardPayment` passa a aceitar `cc_payment?` além de `standard?`.

**Testes de modelo:** os do Up e do Brex para kind, e os nossos do
`CardPayment`.

## 6. Sugerir categoria a partir da Pluggy

**PR novo.** **Prioridade:** baixa.

**Feito em 2026-12-10** (sessão autônoma), sem push nem PR: branch nova
`pluggy-categories` (de `pluggy-core`), 8801238b5 (taxonomia, matcher,
toggle) e ccd63e7b5 (só linha sem categoria); cherry-pick na `chaves` e na
`pluggy`.

- Mapeamento: 01 renda; 0201/0202 tarifas; 0203/0204 empréstimos
  (02030001 financiamento imobiliário → Financiamento / aluguel); 07
  serviços, 0701 contas da casa, 0702 educação (só alias), 0703 esportes e
  academia, 07030003 cuidados pessoais, 0704 lazer; 08 compras (0803 pets
  só alias, 0809 cashback fora); 09 assinaturas (0901 jogos → lazer); 10
  supermercado; 11 alimentação; 12 viagens; 13 doações; 15 impostos; 16
  tarifas; 17 moradia só alias (1701 aluguel, 1702 contas, 1703 reforma,
  1704 IPTU → impostos); 18 saúde; 19 transporte; 20 seguros; 21 lazer.
  Fora: 02 como grupo, 03, 04, 05, 06, 14, 99.
- A Pluggy manda os filhos de Seguros com 9 dígitos (`200100000`); o prefixo
  de 2 dígitos resolve.
- **Desvio do Redbark (decisão para o Diogo):** o Redbark sugere em toda
  sync e só respeita trava. Na cópia do live isso trocaria 983 categorias
  (872 de regra, 68 do `bayes`, 43 do `agent`) pelas da Pluggy, mais
  grossas ("Transporte" no lugar de "Pedágio e estacionamento"); as regras
  só voltam na sync da família. Por isso só sugerimos para linha sem
  categoria. **No live hoje: nenhuma linha muda** (não há linha Pluggy sem
  categoria com código mapeável); vale para as linhas novas.

Hoje não sugerimos categoria.

**Como os outros fazem:** o modelo é o Redbark. Uma taxonomia
(`redbark_account/transactions/category_taxonomy.rb`,
`CATEGORY_GROUPS = { código => { key:, aliases: } }`) liga os códigos do
provedor às chaves das categorias padrão do Sure. Um `CategoryMatcher` com
`Transactions::LocaleAwareCategoryMatching`
(`concerns/transactions/locale_aware_category_matching.rb`) procura entre as
categorias da família pelo nome padrão no idioma dela, depois no padrão, depois
nos aliases. O processor (`redbark_account/transactions/processor.rb:143-171`)
nunca cria categorias, respeita `enable_category_matcher?` e passa
`category_id:` ao `import_transaction`, que aplica por `enrich_attribute` e
respeita travas. Na dúvida, o código fica sem mapeamento: categoria errada é
pior que nenhuma.

**Desenho:**
- `PluggyAccount::Transactions::CategoryTaxonomy` e `CategoryMatcher`, no
  molde do Redbark, resolvendo pelo prefixo mais específico (8, 6, 4, depois
  2 dígitos).
- Sem mapeamento para os grupos do item 5 (transferência, investimento,
  pagamento de cartão) nem para os genéricos.
- Incluir `PluggyAccount` em `Account::Linkable::CATEGORY_MATCHER_PROVIDER_TYPES`
  (`account/linkable.rb:83`).
- Aliases em português (alimentação, restaurantes, mercado, moradia, educação,
  lazer…).
- A categoria da Pluggy vem antes da IA, que só pega linhas sem categoria
  (`auto_categorizer.rb:196`), e não trava nada, então o nosso reconciler não
  muda.

**Chaves padrão do Sure** (`category.rb:119`): income, food_and_drink,
groceries, shopping, transportation, travel, entertainment, healthcare,
personal_care, home_improvement, mortgage_rent, utilities, subscriptions,
insurance, sports_and_fitness, gifts_and_donations, taxes, loan_payments,
services, fees, savings_and_investments.

**Antes de escrever a taxonomia:** baixar a árvore real com `GET /categories`
da Pluggy e fixá-la num teste, como o Redbark faz. A `main` não tem nomes
padrão de categoria em pt-BR (só pt-PT); o nosso commit `b49e6fe9e` adiciona e
ainda não está upstream. Sem ele, uma família pt-BR casa pelos nomes em
inglês ou pelos aliases.

**Testes de modelo:**
`test/models/redbark_account/transactions/category_matcher_test.rb` (`:57`
nomes traduzidos, `:127` fixa os códigos), Monobank
`processor_test.rb:23,38,49`, `test/models/account/linkable_test.rb:66-83`.

## 7. Estabelecimento, contraparte e parcela

**PR novo.** **Prioridade:** baixa.

**Feito em 2026-12-10** (sessão autônoma), sem push nem PR: branch nova
`pluggy-merchants` (de `pluggy-core`), d8c34cc47; cherry-pick na `chaves` e
na `pluggy` (conflito com o item 6 no processor, resolvido reaplicando as
edições).

- **Desvio pequeno:** `extra["pluggy"]["merchant"]` continua sendo o nome
  (string), para não quebrar regra existente; o hash vai em
  `merchant_details`.
- `description_raw` só quando difere de `description`; `installment` só com
  mais de uma parcela.
- **No live (cópia de 2026-12-10):** `merchant` vem nulo nas 336 linhas
  (Itaú, C6, Mercado Pago, Nubank), então nenhum estabelecimento é criado
  hoje. `paymentData` vem em todas (pagador e recebedor com nome e CPF/CNPJ;
  só os nomes entram). As linhas de cartão trazem `payeeMCC`, que poderia
  alimentar o `Transactions::MccTaxonomy` como reserva do item 6 (não feito).

**Como os outros fazem:** `ProviderMerchant` é uma tabela só, compartilhada
entre todas as famílias. O Plaid usa o `merchant_entity_id` do provedor, com
site e logo; os outros usam um hash do nome (`"<fonte>_merchant_<hash>"`).
Contrapartes e a descrição original ficam em `extra["plaid"]`, substituído a
cada sync (`plaid_entry/processor.rb:98-110`), e as regras alcançam o extra
pelo `TransactionDetails`. A detecção de estabelecimento por IA
(`auto_merchant_detector.rb:29-53`) só preenche o site de um merchant do
provedor, então ela soma, não briga.

**Desenho:**
- **Estabelecimento:** só a partir de `merchant` da Pluggy, por
  `find_or_create_merchant`, com id `pluggy_cnpj_<dígitos>` quando houver CNPJ
  e hash do nome como reserva.
- **Contraparte de Pix e TED:** nunca vira merchant, porque costuma ser pessoa
  física e a tabela é compartilhada. Vai para `extra["pluggy"]["payment"]`:
  método e nomes de pagador e recebedor, sem CPF.
- **Parcela:** `extra["pluggy"]["installment"]` com número e total, e
  `bill_post_date`.
- **Também no extra:** `description_raw` e `merchant` como hash (nome, razão
  social, CNPJ, categoria).
- **Não pôr nada em notes:** o reconciler trata qualquer nota como trabalho do
  usuário (nosso `reconciler.rb:94`), e essas linhas nunca seriam limpas.
- **Não mudar o `name` agora:** ele é regravado em toda linha Pluggy sem trava
  na sync seguinte e quebra regras de `=`/`!=` (`docs/llm-guides/providers.md:114-135`).
- **Ajuste no reconciler:** a IA trava `merchant_id` quando preenche o site,
  sem registro de enriquecimento. O nosso reconciler só considera automáticas
  as travas de `ai` e `similar` (nosso `reconciler.rb:60-63`), então leria
  essas linhas como editadas pelo usuário. Incluir `pluggy` na lista.

Não fazer limpeza de nomes com listas fixas de lojas e frases em português no
código: isso é papel das regras e da IA do Sure.

## 8. Pequenos

**PR:** #6274 (core). **Prioridade:** baixa, mas rápidos.

**Feito em 2026-12-10** (sessão autônoma), sem push. `pluggy-core`
5fb719682 (segredo vencido), 8b7e0f405 (centavos), 9d399fcad (sinal);
cherry-pick na `pluggy-investments`, `pluggy-card-payment`,
`pluggy-card-bills`, `chaves` e `pluggy`.

- **Segredo vencido:** a doc da Pluggy (Authentication e Security →
  Credentials) diz `401` com `codeDescription` `CLIENT_SECRET_EXPIRED`; o
  corpo real de um erro do `/auth` é `{message, code, codeDescription,
  errorId}` (conferido com chaves falsas: `CLIENT_KEYS_UNAUTHORIZED`). O
  fixture usa esse formato. A mesma página documenta `CLIENT_DISABLED`
  (aplicação desativada), que segue como "credenciais inválidas".
- **Centavos:** `round_money` no `PluggyAccount::DataHelpers`, aplicado ao
  valor do lançamento e ao valor da operação estrangeira (`fx_amount`).
- **Sinal:** nenhuma divergência no live (336 linhas em cinco contas, cópia
  de 2026-12-10). O processor devolve `sign_mismatch_ids` e o
  `PluggyAccount::Processor` grava um `DebugLogEntry` por conta e sync.

- **Segredo vencido.** O segredo do cliente Pluggy vence em 180 dias, e o
  `/auth` responde `CLIENT_SECRET_EXPIRED`. Hoje todo 400/401/403 do `/auth`
  vira `:invalid_credentials` sem ler o corpo (nosso `provider/pluggy.rb:79-82`).
  O syncer do kit só tem duas mensagens, `credentials_invalid` e `failed`
  (`provider_item/syncer.rb:163-170`); o Wise sobrescreve
  `user_safe_error_message` para ter uma terceira (`wise_item/syncer.rb:175-181`).
  Desenho: ler o corpo do `/auth` e, com `CLIENT_SECRET_EXPIRED`, levantar
  `AuthenticationError` do tipo `:client_secret_expired` com mensagem própria
  ("gere um novo segredo no painel da Pluggy"); sobrescrever
  `user_safe_error_message` no `PluggyItem::Syncer` como o Wise; um ramo igual
  em `PluggyItem#upstream_item_problem`. Continuar `AuthenticationError`
  mantém o fluxo de `requires_update` e reconectar. **Conferir antes** o
  status e o corpo reais da resposta, para o fixture do teste.
- **Centavos.** A Pluggy manda floats como `55.900000000001`. Nenhum adapter
  arredonda; a coluna é decimal(19,4), então o que é gravado já sai 55,9000. O
  risco é antes de gravar: a busca de duplicata compara o valor sem
  arredondar (`provider_import_adapter.rb:840-857`), e a soma do item 1
  também. Arredondar só valores em dinheiro, pela precisão da moeda
  (`.round(Money::Currency.new(c).default_precision)`, como `vehicle.rb:105`),
  num helper ao lado do `parse_decimal`. Quantidades e preços de investimento
  ficam como vêm.
- **Sinal.** Manter a regra atual (cartão mantém o sinal da Pluggy, banco
  inverte). O TrueLayer tem DEBIT/CREDIT e faz igual, guardando o tipo só como
  metadado (`truelayer_entry/processor.rb:82-86, 106`). O Enable Banking usa
  valor absoluto mais indicador só porque seus valores vêm sem sinal, e
  precisa de remendo para bancos que mandam o indicador errado. Registrar com
  `DebugLogEntry.capture` quando sinal e `type` discordarem, e só mudar se o
  live mostrar que o sinal é que está errado.

## 9. Achados da conferência de investimentos (pergunta do JJ no #6275)

**PR:** #6275 (investments). **Feito em 2026-12-10** (sessão autônoma), sem
push: `pluggy-investments` 2f3e822ff (savepoint) e f4a4007e5 (`parse_date`),
cherry-pick na `chaves`, merge na `pluggy` e na `pluggy-loans`.

- O teste da corrida usa uma violação real do índice único: sem o savepoint
  ele falha com `PG::InFailedSqlTransaction`.
- Datas: no live (cópia de 2026-12-10) só há 2 movimentos, ambos às
  `T00:00:00.000Z`, que o `parse_date` mantém como vêm. Um horário fora da
  meia-noite UTC passa a cair no dia local da família (teste novo).
- **Preço estimado em título compartilhado (medido):** 26 títulos Pluggy no
  live, nenhum em mais de uma conta, uma família só. Os dois Tesouros são
  chaveados pelo ISIN (`BRSTNCNTB4U6`, `BRSTNCNTF1Q6`), então uma segunda
  conexão com o mesmo título dividiria o título e as estimativas; os CDBs não.
  Não dá para medir o erro sem essa segunda conexão. Fica como está.

O Sure não tem pipeline compartilhado de investimentos: cada corretora tem
seus próprios `HoldingsProcessor`, `ActivitiesProcessor` e `DataHelpers` e
chama o `Account::ProviderImportAdapter`. O nosso segue esse formato e não
repete nenhum helper compartilhado. Ficaram três pontos:

- **Criar título em transação própria.** Envolver o create de
  `unlisted_security` (nosso `investments/data_helpers.rb:35`) em
  `Security.transaction(requires_new: true)`, como IBKR
  (`ibkr_account/data_helpers.rb:189`) e Trade Republic
  (`trade_republic_account/data_helpers.rb:311`). Prometido na resposta ao JJ.
- **Um leitor de data só.** Trocar `ActivitiesProcessor#movement_date`
  (`:162`) pelo `PluggyAccount::DataHelpers#parse_date`. Cuidado: uma data
  com hora passa a ser lida no fuso da família; conferir os testes. Prometido
  na resposta ao JJ.
- **Preço estimado em título compartilhado (verificar).** Preços são globais
  por título. Um título de renda fixa identificado por `code`/`isin` (Tesouro
  Direto) recebe os preços estimados do `FixedIncomePricer` de qualquer conta
  que tenha sincronizado por último, e o pricer apaga os estimados nas datas
  que conhece (`fixed_income_pricer.rb:51`). Com duas conexões que tenham o
  mesmo título (a da esposa do Diogo, por exemplo), uma pode reescrever a
  estimativa da outra. Para Tesouro o preço unitário é o mesmo de mercado, então
  o erro deve ser pequeno, mas é preciso medir. CDBs usam o id da Pluggy e não
  são afetados.

## 10. Cartão: autorização pendente velha e parcelas antigas (contribuição do Igor)

**PR:** #6274 (core). **Feito em 2026-12-09**, só local, sem push.

O Igor Oliveira abriu diogochaves/sure#1 com um cartão XP Visa pelo Meu
Pluggy. O PR em si tinha conflito (partiu de uma `pluggy-core` reconstruída
depois), então o commit dele entrou por cherry-pick, com ele como autor:

- **Compra parcelada contada duas vezes.** A XP deixa o valor total da compra
  `PENDING`, sem fatura, por meses, ao lado das parcelas lançadas. Autorização
  de cartão pendente, sem fatura, com mais de 30 dias deixa de ser importada.
- **Parcelas antigas no mês da compra.** Em dados de antes de meados de 2025,
  a parcela *n* datada a até 7 dias da compra e sem `billPostDate` vai para
  *n* − 1 meses depois da compra.

Ajuste nosso por cima: a autorização importada enquanto era recente ficava no
Sure, porque a Pluggy continua informando e o reconciler a mantém. Agora ela é
excluída com `Entry.auto_exclude_stale_pending(mark: true)` (como SimpleFIN e
Enable Banking), e volta se a Pluggy lançar com o mesmo id.

Commits: `pluggy-core` d3b567cbe + a20bac137; `pluggy-investments` d561a29f6 +
341af9818; `pluggy-card-payment` 1128520d1 + eff4cc4f8; `chaves` 8781fc765 +
5de69e28c. Enviados em 2026-12-09.

**Ligação com o item 1:** a parcela movida para a frente pode cair no futuro.
A soma das parcelas futuras do item 1 precisa usar a data ajustada
(`installment_date`), não a data crua da Pluggy.

**PR #1 fechado em 2026-12-09** com o comentário de
`~/code/prumo/gestao/.local/sure/rascunho-pr1-igor.md`.

## 11. Datas do cartão numa leitura completa

**PR:** #6274 (core). **Prioridade:** alta. Achado no ensaio do item 5 e
**feito em 2026-12-09**, enviado e no ar (imagem 5c02242bb), com releitura
completa das contas Pluggy no deploy. Commits: `pluggy-core`
319977eb0; `pluggy-investments` c49b5d19d; `pluggy-card-payment` 477554812;
`chaves` cde8f3dca; `pluggy` d7844516c (merge).

**Regra revista em 2026-12-09** (veredito da sessão Fable,
`gestao/.local/sure/pesquisa-pluggy/H-veredito-parcelas-e-endpoints.md`),
enviada e no ar desde 2026-12-10 (imagem 75bc2379a). Commits: `pluggy-core` e04ce8228;
`pluggy-investments`, `pluggy-card-payment` e `chaves` por cherry-pick;
`pluggy` 5e8f00ebc (merge). O período de cada `billId` vem das linhas do
snapshot que não são parcela 2+, e a parcela só vai para compra + (n−1) meses
quando tem `billId`, não tem `billPostDate` e a data cai fora do período da
própria fatura. Sem `billId`, ou de fatura sem período conhecido, fica. Saíram
a janela de 7 dias e o agrupamento. No export do Ultravioleta (2.047 linhas,
19 faturas, 317 candidatas) move 0, inclusive as 2 Amazon PENDING sem `billId`
que a regra anterior moveria. Na XP é inferência: falta o Igor rodar no cartão
dele. Com `/bills`, as faturas viram a primeira fonte do período (cobre a sync
com janela, que pode trazer só parcelas de uma fatura).

**Conferir antes do deploy:** releitura completa numa cópia do live, que deve
ficar igual ao live (0 movidas, fechamentos iguais).

Uma releitura completa do Ultravioleta mudava a data de 99 lançamentos
antigos, e o saldo no fechamento deixava de bater com a fatura paga (até
R$ 900 por mês). Subagente, sobre um export da cópia:

- **52 eram da regra do item 10**, e no Nubank a data do live era a certa em
  todos: 34 parcelas antecipadas (as parcelas 2..n vêm datadas no dia da
  antecipação, todas na mesma fatura, ao lado de um "Desconto Antecipação")
  e 18 parcelas 2 de compras de fim de mês (já datadas no início da fatura
  seguinte, a menos de 7 dias da compra).
- **47 mudavam um dia**, pela leitura das datas `T00:00:00.001Z` "como
  escritas". Ali a data nova é a certa: bate com o `billPostDate` e põe cada
  "IOF de volta" no dia do IOF.
- `billPostDate` não serve para datar: em 324 linhas é o dia seguinte à
  compra.

Correção: a regra só move parcelas quando várias da mesma compra vêm no mesmo
dia, cada uma numa fatura (`billId`) diferente, que é o caso da XP do Igor, ou
quando não têm `billId`. Recalculada na cópia, a releitura completa fica igual
ao live, mês a mês, e a foto só muda no gasto estimado dos orçamentos (as 10
aplicações do item 5 deixam de ser gasto).

**Fechamento das faturas: resolvido em 2026-12-10 (não era erro).** As linhas de cada `billId` (sem o
"Pagamento recebido", que a Pluggy põe na fatura seguinte), aos valores em reais com que o Sure as lança,
somam o `totalAmount` de `/bills` ao centavo em 18 das 19 faturas do Ultravioleta (a primeira, 06/2025,
começa antes do histórico). As diferenças no "fechamento" vinham da medição por data: o saldo no dia 1º
contra o total da fatura. Com o saldo diário do live, decompondo a diferença em linhas da fatura datadas
depois do corte e linhas de faturas seguintes datadas até o corte, sobra **zero ao centavo** em todas as
faturas fechadas:
- 03/2026 (+88,49): uma compra de 01/03 que entrou na fatura de abril.
- 05/2026 (−2.607,66): a antecipação de 02/05 (43 parcelas futuras + 11 "Desconto Antecipação", todas
  com o `billId` de maio, fechamento em 04/05). A antecipação entra certa: parcelas datadas no dia dela,
  na fatura corrente, com o desconto como crédito.
- 06/2026 (+578,51): uma compra de 01/06 que foi para a fatura de julho.

Nenhum corte por data reproduz a fatura: toda fatura tem compras datadas 1 a 3 dias antes do fechamento
que caem na seguinte (o banco processa depois do corte; parcelas 2+ datadas no próprio dia do
fechamento). Os números antigos (+117,73, −2.578,42, +607,75) eram da mesma medição, antes das
correções de data dos itens 10 e 11.

O rascunho de fechamento do PR do Igor
(`~/code/prumo/gestao/.local/sure/rascunho-pr1-igor.md`) precisa mencionar
a regra por período da fatura no lugar da regra dele.

## 12. Faturas (`/bills`) e empréstimos (`/loans`)

**Feito em 2026-12-09; enviado e no ar em 2026-12-10 (imagem 75bc2379a).** Veredito em
`gestao/.local/sure/pesquisa-pluggy/H-veredito-parcelas-e-endpoints.md`;
decisões do Diogo: período só por `billClosingDate` por ora (o `dueDate` espera
dados da XP), a fatura preenche pagamento mínimo e dias do cartão, cheque
especial e adiantamento ficam de fora sempre.

**Faturas** — branch `pluggy-card-bills` (sobre `pluggy-core`): 38f9d6a9d lê
`/bills` de cada cartão (coluna criptografada `raw_bills_payload`, migração
20261210120000, `CURRENT_BACKFILL_VERSION` 14 → 15) e soma ao período de cada
fatura o que as datas de fechamento dão (do fechamento anterior ao dela, 3 dias
de folga); 0a1b78300 preenche `minimum_payment` (toda sync) e `due_day` /
`statement_close_day` (só vazios), respeitando travas. `chaves` 86368a44d +
19c858982 + 789c3c469 + (2026-12-10) 0aeed6f64 no `pluggy-card-bills`: `available_credit` do
`creditData.availableCreditLimit` da conta (= o disponível do app do banco, R$ 3.298,64 no
Ultravioleta), e mínimo/vencimento do `creditData` quando não há faturas (stubs dos testes do importer, que aqui lê
investimentos). Ultravioleta: as 6 faturas com fechamento contêm o período das
linhas; a regra continua movendo 0.

**Empréstimos** — branch `pluggy-loans` (sobre `pluggy-investments`, que já tem
contas sintéticas, `offered_as?` e as exceções do prune): 46bec65c8. Cada
empréstimo com saldo devedor (`payments.contractOutstandingBalance`; o
`totalRemainingAmount` não está documentado) vira a conta `loan-<id>`, oferecida
só como Loan; cheque especial, adiantamento e `kind`
UNARRANGED_ACCOUNT_OVERDRAFT ficam de fora; empréstimo que some vai a zero.
Termos (valor, data, prazo, tipo de taxa, taxa anual se pré-fixada) só em campos
vazios. Testes no formato da API (`test/fixtures/files/pluggy/loans.json`).
`chaves` 40980e3fd + 0cf6f8d96 (o setup do fork cria a conta com o saldo da
Pluggy com sinal; a primeira sync acerta). No Itaú real: os 2 contratos ficam
de fora, nenhuma conta nova.

**Ensaio e deploy (2026-12-10):** releitura completa numa cópia do live sem
nenhum lançamento mudado e fotos iguais; Ultravioleta com 19 faturas, mínimo
1.460,49, dias 10 e 3. O live já guardava `encryption_backfill_completed_version`
15 (de um commit do fork de 01/12) e o backfill em seco não acha nada para
cifrar, então não foi preciso rodá-lo.
**Decidido (Diogo, 2026-12-10):** as faturas entram no #6302 (`pluggy-card-bills` mesclada na `pluggy-card-payment`), e os empréstimos viram PR novo em draft quando os três saírem do draft (textos em `gestao/.local/sure/rascunho-respostas-pluggy-6.md`); `pluggy` tem os dois.
**Conferência contra `totalAmount`: feita em 2026-12-10** (`pluggy-card-bills` ed796c183, cherry-pick
na `chaves` a89a6dcc5 e na `pluggy` 80faf4cb0). A cada sync de cartão, a fatura fechada que o snapshot
cobre por inteiro e cujas linhas não somam o total vira um `DebugLogEntry` (fatura e diferença); nada é
alterado. No live: nenhuma. **Âncora por fatura: descartada**: o histórico já fecha, e ancorar o dia do
fechamento no total levaria as compras de borda para o mês errado.

**Resíduo de ≈ R$ 29 (item 1): explicado.** O "≈ 29,24" era uma compra (Ifd, 29,24) que o Nubank já
contava no limite e a Pluggy só listou em 08/12. Hoje sobra 24,28 no ciclo aberto, do mesmo tipo: o
saldo da Pluggy (5.181,36 − 2.922,31 de parcelas futuras = 2.259,05) é 24,28 maior que todas as linhas
que ela lista até hoje (2.234,77), e todas estão no Sure. Está do lado da Pluggy; deve sumir quando a
compra aparecer. Nada a mudar no Sure.
