require "test_helper"

class Goals::FundingAccountsBreakdownComponentTest < ViewComponent::TestCase
  test "an investment account is labelled with its own subtype, translated" do
    account = Account.new(name: "Broker", accountable: Investment.new(subtype: "brokerage"), currency: "USD")
    component = Goals::FundingAccountsBreakdownComponent.allocate

    I18n.with_locale(:"pt-BR") do
      assert_equal "Corretagem", component.accountable_label(account)
    end
  end
end
