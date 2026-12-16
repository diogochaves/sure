# frozen_string_literal: true

require "test_helper"

class PluggyAccount::LoanDetailsProcessorTest < ActiveSupport::TestCase
  setup do
    @loans = JSON.parse(file_fixture("pluggy/loans.json").read)
    @pluggy_account = pluggy_accounts(:one)
  end

  def link_loan(loan)
    @pluggy_account.update!(account_id: "loan-#{loan['id']}", account_type: "LOAN", raw_payload: { "type" => "LOAN", "loan" => loan })
    account = @pluggy_account.pluggy_item.family.accounts.create!(name: "Empréstimo", balance: 0, currency: "BRL", accountable: Loan.new)
    AccountProvider.create!(account: account, provider: @pluggy_account)
    account
  end

  test "a pre-fixed loan gets its amount, start, term and annual rate" do
    account = link_loan(@loans[0])

    PluggyAccount::LoanDetailsProcessor.new(@pluggy_account.reload).process

    loan = account.reload.accountable
    assert_equal BigDecimal("12000"), loan.initial_balance
    assert_equal Date.new(2025, 3, 10), loan.start_date
    assert_equal 24, loan.term_months
    assert_equal "fixed", loan.rate_type
    # 1.5% a month, compounded: 19.562% a year.
    assert_equal BigDecimal("19.562"), loan.interest_rate
    assert_equal "other", loan.subtype
  end

  test "a post-fixed loan is variable, with no rate taken from its spread" do
    account = link_loan(@loans[1])

    PluggyAccount::LoanDetailsProcessor.new(@pluggy_account.reload).process

    loan = account.reload.accountable
    assert_equal "variable", loan.rate_type
    assert_nil loan.interest_rate
    assert_equal 48, loan.term_months
    assert_equal "auto", loan.subtype
  end

  test "details the loan has, or the user locked, are kept" do
    account = link_loan(@loans[0])
    loan = account.accountable
    loan.update!(term_months: 36)
    loan.lock_attr!(:interest_rate)

    PluggyAccount::LoanDetailsProcessor.new(@pluggy_account.reload).process

    loan.reload
    assert_equal 36, loan.term_months
    assert_nil loan.interest_rate
    assert_equal BigDecimal("12000"), loan.initial_balance
  end

  test "an account that is not a Pluggy loan is left alone" do
    account = @pluggy_account.pluggy_item.family.accounts.create!(name: "Conta", balance: 0, currency: "BRL", accountable: Loan.new)
    AccountProvider.create!(account: account, provider: @pluggy_account)

    PluggyAccount::LoanDetailsProcessor.new(@pluggy_account.reload).process

    assert_nil account.reload.accountable.initial_balance
  end
end
