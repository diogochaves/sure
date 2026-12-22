# frozen_string_literal: true

require "test_helper"

class Provider::PluggyAdapterTest < ActiveSupport::TestCase
  test "a new account gets one Pluggy entry, and each connection one entry for linking an existing account" do
    second = families(:dylan_family).pluggy_items.create!(name: "C6", client_id: "c", client_secret: "s", pluggy_item_id: "item-2")

    configs = Provider::PluggyAdapter.connection_configs(family: families(:dylan_family))

    generic = configs.select { |config| config[:new_account_path] }.sole
    assert_equal "pluggy", generic[:key]
    assert_not_includes generic[:new_account_path].call("Depository", "/accounts"), "pluggy_item_id"
    assert_nil generic[:existing_account_path]

    per_bank = configs.select { |config| config[:existing_account_path] }
    assert_equal [ "pluggy_#{pluggy_items(:one).id}", "pluggy_#{second.id}" ].sort, per_bank.map { |config| config[:key] }.sort
    c6 = per_bank.find { |config| config[:key] == "pluggy_#{second.id}" }
    assert_equal "Pluggy - C6", c6[:name]
    assert_includes c6[:existing_account_path].call("acc-1"), "pluggy_item_id=#{second.id}"
  end

  test "a family without a connection gets one entry for both" do
    config = Provider::PluggyAdapter.connection_configs(family: families(:empty)).sole

    assert_equal "pluggy", config[:key]
    assert_includes config[:new_account_path].call("Depository", "/accounts"), "select_accounts"
    assert_includes config[:existing_account_path].call("acc-1"), "account_id=acc-1"
  end

  test "the entries follow the user's language" do
    config = I18n.with_locale(:"pt-BR") { Provider::PluggyAdapter.connection_configs(family: families(:dylan_family)) }.last

    assert_equal "Conectar via Test Pluggy", config[:description]
  end

  test "an account's bank is the one Pluggy names, else the connection's name" do
    item = pluggy_items(:one)
    adapter = Provider::PluggyAdapter.new(pluggy_accounts(:one))
    assert_equal "Test Pluggy", adapter.institution_name
    assert_nil adapter.institution_domain

    item.update!(institution_name: "Itaú", institution_domain: "itau.com.br")
    adapter = Provider::PluggyAdapter.new(pluggy_accounts(:one).reload)
    assert_equal "Itaú", adapter.institution_name
    assert_equal "itau.com.br", adapter.institution_domain
  end
end
