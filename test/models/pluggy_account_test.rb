# frozen_string_literal: true

require "test_helper"

class PluggyAccountTest < ActiveSupport::TestCase
  DATA = { "id" => "pa-9", "name" => "Checking", "type" => "BANK", "currencyCode" => "USD", "balance" => 123.45 }.freeze

  setup do
    @item = create_item("item-1")
  end

  test "an account from the API is stored with its raw payload" do
    account = PluggyAccount.upsert_from_pluggy!(DATA, pluggy_item: @item).reload

    assert_equal @item, account.pluggy_item
    assert_equal [ "pa-9", "Checking", "BANK", "USD", BigDecimal("123.45") ],
                 [ account.account_id, account.name, account.account_type, account.currency, account.current_balance ]
    assert_equal DATA, account.raw_payload
  end

  test "an account read again is updated, not doubled" do
    account = PluggyAccount.upsert_from_pluggy!(DATA, pluggy_item: @item)

    assert_no_difference "PluggyAccount.count" do
      PluggyAccount.upsert_from_pluggy!(DATA.merge("balance" => 10), pluggy_item: @item)
    end
    assert_equal 10, account.reload.current_balance
  end

  test "the same account under a second connection is another row" do
    other_item = create_item("item-2")
    first = PluggyAccount.upsert_from_pluggy!(DATA, pluggy_item: @item)
    second = PluggyAccount.upsert_from_pluggy!(DATA.merge("balance" => 10), pluggy_item: other_item)

    assert_not_equal first, second
    assert_equal [ @item, BigDecimal("123.45") ], [ first.reload.pluggy_item, first.current_balance ]
  end

  test "a given name replaces Pluggy's, which stays in the raw payload" do
    account = PluggyAccount.upsert_from_pluggy!(DATA, pluggy_item: @item, name: "Nubank · Conta")

    assert_equal "Nubank · Conta", account.name
    assert_equal "Checking", account.raw_payload["name"]
  end

  test "an account without a currency, or with one Sure does not know, is in reais" do
    [ nil, "", "XXZ" ].each do |code|
      assert_equal "BRL", PluggyAccount.upsert_from_pluggy!(DATA.merge("currencyCode" => code), pluggy_item: @item).currency
    end
  end

  test "an account without an id is refused" do
    assert_raises(ActiveRecord::RecordInvalid) { PluggyAccount.upsert_from_pluggy!(DATA.except("id"), pluggy_item: @item) }
  end

  private

    def create_item(pluggy_item_id)
      PluggyItem.create!(family: families(:dylan_family), name: "Nubank", client_id: "c", client_secret: "s", pluggy_item_id: pluggy_item_id)
    end
end
