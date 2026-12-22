# Connecting Your Bank with Pluggy

[Pluggy](https://pluggy.ai) reads Brazilian banks through Open Finance. Connect it to Sure to sync your **accounts**, **transactions** and **credit cards**.

> [!IMPORTANT]
> Adding a Pluggy connection is an **admin** action. If you're not an admin, ask yours to add it with your Pluggy details (see [Household](#each-person-uses-their-own-pluggy-account)).

> [!WARNING]
> The steps on Pluggy's side were last checked on **20 December 2026**. If a step no longer matches, follow [Pluggy's own guide](https://passport.pluggy.ai/api-guide) and tell us so we can update this page.

## Before you start: Pluggy Passport

[Pluggy Passport](https://passport.pluggy.ai) is your personal Pluggy account, for your own data. It used to be called Meu Pluggy. You connect your banks there, and get the three things Sure reads them with: the **Client ID**, the **Client Secret** and each bank's **Item ID**.

```
your banks ──Open Finance──▶ Pluggy Passport ──Acesso via API──▶ one Item ID per bank ──▶ one Sure connection per bank
```

Personal use is free, for up to 5 banks of the same person. If you set Pluggy up before December 2026, your connections keep working as they are.

Passport is in Portuguese; the steps below use its labels.

## Setting it up

### 1. Connect your banks in the Carteira

Sign in at [passport.pluggy.ai](https://passport.pluggy.ai) and connect each bank in the **Carteira** (**Adicionar conexão**). You authorize each one in the bank's app.

### 2. Verify your account with your CPF

Passport shares nothing until the account is verified. Click **Verificar agora**. The quickest way is **Usar uma conexão existente**: choose a bank you already connected, that is up to date and in your own name, and click **Verificar com esta conexão**.

Pluggy ties each account to one CPF, and each CPF to one account.

### 3. Create the API access

When the verification ends, Pluggy's screen highlights AI assistants (**Abrir no Claude** and the like). Sure doesn't need that: click the small link **Criar credenciais de API** below it, or open **Acesso via API** in the top menu.

1. Keep **Criar um time novo** selected.
2. Under **Quais conexões estes apps podem ler?**, tick each bank Sure should read. They come unticked.
3. Click **Criar acesso**.

### 4. Copy the Client ID and Client Secret

The window **Suas credenciais** shows both. The **Client Secret is shown only this once**: keep it somewhere safe, such as a password manager, before you close it. If you lose it, **Gerar novo secret** on the same page makes another.

### 5. Copy each bank's Item ID

Under **Conexões na API**, each bank you shared is marked **Disponível na API**, with its **itemId** and a **Copiar** button. A bank you connect later is not shared on its own: select it here first.

### 6. Add the connections in Sure

Open **Settings → Bank sync → Pluggy** and add one connection for **each bank**:

- **Connection name**: the bank and, in a household, whose it is ("Nubank · Maria"). Pluggy does not tell Sure which bank it is, so the name is yours to give.
- **Client ID** and **Client Secret**, from step 4. They are the same for all of one person's banks: from the second bank on, pick **Same as …** one of your connections instead of typing them again. For someone else's bank, type theirs: yours can't read it.
- **Item ID**: that bank's, from step 5.

Sure checks the Item ID with Pluggy before saving, and then starts the first sync.

With a **commercial Pluggy plan** there is no Item ID to copy: enter your Client ID and Client Secret, open **Have a commercial Pluggy plan?** and click **Open Pluggy Connect**. You choose the bank and log in there, and the connection is saved when it finishes. If Sure can't save it, the form comes back with the Item ID filled in: type the secret again and add it, instead of opening Pluggy Connect, which would create a second item.

### 7. Set up the accounts

Nothing is created on its own. When the first sync finishes, the connection's card shows **Set Up New Accounts**: confirm which of the bank's accounts to add, and their types. Accounts that Pluggy reports later show up the same way.

### Each person uses their own Pluggy account

A Passport account holds one person's banks, since Open Finance only shares a person's own accounts. In a household, **each person** does steps 1 to 5 in their own Passport. An admin then adds the connections in Sure, each with the Client ID and Client Secret of the person whose bank it is.

## Keeping it working

- **Pluggy updates the data about once a day.** **Sync** in Sure reads what Pluggy has; it can't make Pluggy read the bank sooner.
- **The Client Secret lasts 180 days.** Before then, generate a new one (**Gerar novo secret**, under **Acesso via API**) and enter it in one of your connections in Sure. The others of yours that used the old one get it too.
- **Each bank's consent** has its own expiry. When it ends, or the bank's login fails, the connection's card in Sure shows **Needs attention**. The balances stay, but stop updating. Reconnect the bank in the Carteira, then check under **Conexões na API** that it is still selected and whether its Item ID changed. If it did, enter the new one in the connection in Sure.
- **Revogar acesso**, under **Acesso via API**, ends Sure's access to every bank at once.

A bank connected through **Pluggy Connect** is renewed in Sure: open its connection in **Settings → Bank sync → Pluggy** and click **Reconnect**. Deleting such a connection also deletes it at Pluggy, with the bank login kept there; when Pluggy can't be reached, nothing is removed and you can try again. When Pluggy refuses for good, because the Client Secret expired, say, the connection goes from Sure only, and Sure tells you to remove the bank at Pluggy. A bank from Pluggy Passport stays in your Carteira.

The card also warns while the data still arrives, so you can act in time: when a bank's consent ends within 14 days, and when Pluggy has not updated the bank, or some of its accounts, for 3 days. If an account was closed at the bank, unlink or disable it in Sure. **Settings → Bank sync** shows the same.

## Common problems

| What you see | Why | What to do |
| --- | --- | --- |
| **Acesso via API** only says it is for verified accounts | The account isn't verified | Do step 2 |
| After verifying, you only see **Abrir no Claude** | Pluggy's screen leads with AI assistants | Click **Criar credenciais de API**, the small link below |
| A bank shows "Titular diferente do CPF verificado" | It is in someone else's name, or never finished updating | Reconnect it in the Carteira. If it stays, it belongs in that person's Passport |
| No bank says **Disponível na API** | None was ticked when the access was created | Select them under **Conexões na API** |
| "Pluggy has no item with this ID for these credentials" in Sure | The Item ID is another person's, or was copied from elsewhere in Passport | Use the **itemId** under **Conexões na API** of the account whose Client ID you entered |
| "Pluggy did not accept the client ID and secret" | A typo, or the secret was replaced | Generate a new secret and enter it |
| After reconnecting a bank, its accounts show up as new ones | Pluggy gave them new IDs | In Sure, unlink each old account from Pluggy, then link it to the new one: its history stays |

## What Sure does with the data

- **Transactions** are read for the accounts you set up or linked: in full the first time, then again from 60 days before the last complete read, since a card purchase can change until its bill closes. Rows the bank reports late come in too, whatever their date.
- **Transactions Pluggy gives a new ID**, all of them when a bank is connected again, keep the entry they had, with what you did to it.
- **Transactions Pluggy stops reporting** in the period just read, such as an authorization that never posts, are removed. One you edited is kept. The debug log names each one.
- **Pending transactions** follow the instance's setting. A card purchase already on a bill counts as posted. A payment you scheduled at the bank comes as pending, on its day, for the banks that share them (Itaú and C6 Bank so far).
- **A credit card's balance** is what Pluggy reports (the limit in use) less the installments of the coming bills, which Sure books on their own days. The projected balance is Pluggy's figure.
- **Foreign purchases** are booked at the amount your account was charged, with the original amount kept.
- **Money moved between your own accounts, or in and out of investments,** is not counted as spending or income, from Pluggy's category. A cash withdrawal, interest and dividends are.
- **An account Pluggy stops listing** is removed if it isn't linked; a linked one keeps its history.

## What works and what doesn't

Pluggy support is **alpha**. It has been used daily with checking accounts at Nubank, C6 Bank, Itaú and Mercado Pago, and with Nubank and C6 credit cards. Other banks may work, but nobody has confirmed it.

- **Investments** show only the balance Pluggy reports for the account, not the positions.
- **A credit card payment can show up before the account that paid it**, by a day or more, and counts as income until then. Leave it as it is: when the debit arrives, Sure suggests the two as a payment, and **Confirm match** settles it. If automatic transfer matching is off for your family, match the two yourself.
- **Pluggy Connect** and **loans** are covered by automated tests only.

If you've used a bank that isn't listed, or something here is out of date, tell us.

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `PLUGGY_API_BASE_URL` | `https://api.pluggy.ai` | Pluggy's API. Must be HTTPS, unless it is on this machine. |
| `PLUGGY_INCLUDE_PENDING` | _(the instance's setting)_ | `0` leaves pending transactions out, `1` imports them. |

---

← Back to the [Onboarding Guide](../onboarding/guide.md)
