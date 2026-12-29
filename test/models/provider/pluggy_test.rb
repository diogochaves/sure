# frozen_string_literal: true

require "test_helper"

class Provider::PluggyTest < ActiveSupport::TestCase
  API = "https://api.pluggy.ai"
  CREDENTIALS = { client_id: "client", client_secret: "secret" }.freeze

  setup do
    @auth = stub_auth(body: { apiKey: "key-1" })
  end

  # Authentication

  test "the client id and secret are traded for a key that goes in X-API-KEY" do
    item = stub_api("/items/item-1", body: { id: "item-1", status: "UPDATED" }, headers: { "X-API-KEY" => "key-1" })

    assert_equal "UPDATED", get_item[:status]
    assert_requested @auth
    assert_requested item
  end

  test "one client asks for a single key" do
    stub_api("/items/item-1", body: { id: "item-1" })

    provider = client
    2.times { provider.get_item }

    assert_requested @auth, times: 1
  end

  test "a key Pluggy no longer accepts is replaced once and the request sent again" do
    stub_auth({ body: { apiKey: "stale" } }, { body: { apiKey: "fresh" } })
    stub_api("/items/item-1", status: 401, body: {}, headers: { "X-API-KEY" => "stale" })
    stub_api("/items/item-1", body: { id: "item-1" }, headers: { "X-API-KEY" => "fresh" })

    assert_equal "item-1", get_item[:id]
  end

  test "a new key that is refused too fails instead of asking for another" do
    stub_api("/items/item-1", status: 401, body: {})

    assert_equal :unauthorized, assert_raises(Provider::Pluggy::AuthenticationError) { get_item }.error_type
    assert_requested :post, "#{API}/auth", times: 2
  end

  test "wrong credentials are told apart from an expired secret, and neither is tried again" do
    { [ 400, nil ] => :unauthorized,
      [ 401, "CLIENT_KEYS_UNAUTHORIZED" ] => :unauthorized,
      [ 401, "CLIENT_SECRET_EXPIRED" ] => :client_secret_expired }.each do |(status, code), expected|
      WebMock.reset_executed_requests!
      stub_auth(status: status, body: { codeDescription: code })

      error = assert_raises(Provider::Pluggy::AuthenticationError) { get_item }
      assert_equal expected, error.error_type
      assert_requested :post, "#{API}/auth", times: 1
    end
  end

  test "an application that does not allow this address is not told its credentials are wrong" do
    stub_auth(status: 403, body: { codeDescription: "CLIENT_IP_NOT_ALLOWED" })

    assert_equal :access_forbidden, assert_raises(Provider::Pluggy::AuthenticationError) { get_item }.error_type
  end

  test "an answer to /auth without a key is an authentication error" do
    stub_auth(body: {})

    assert_raises(Provider::Pluggy::AuthenticationError) { get_item }
  end

  test "a base URL that is not HTTPS is refused unless it is on this machine" do
    with_base_url("http://pluggy.example.com") do
      assert_raises(Provider::Pluggy::ConfigurationError) { get_item }
    end
    with_base_url("http://localhost:4010") { assert_equal "http://localhost:4010", Provider::Pluggy.base_url }
    assert_not_requested @auth
  end

  # Errors

  test "an error reads as a translated sentence, and only Pluggy's reason goes to the log" do
    stub_api("/items/item-1", status: 400, body: { message: "itemId must be a UUID", data: "private" })
    Rails.logger.stubs(:warn)
    Rails.logger.expects(:warn).with("Pluggy request failed (400): itemId must be a UUID")

    error = assert_raises(Provider::Pluggy::Error) { get_item }
    assert_equal :bad_request, error.error_type
    assert_equal I18n.t("pluggy_items.api_errors.bad_request"), error.message
  end

  test "each failed status has its own error type" do
    { 403 => :access_forbidden, 404 => :not_found, 418 => :fetch_failed, 500 => :server_error }.each do |status, expected|
      stub_api("/items/item-1", status: status, body: {})

      assert_equal expected, assert_raises(Provider::Pluggy::Error) { get_item }.error_type
    end
  end

  test "a success that is empty or not JSON is a failure" do
    [ "", "<html>gateway</html>" ].each do |body|
      stub_request(:get, "#{API}/items/item-1").to_return(status: 200, body: body, headers: { "Content-Type" => "application/json" })

      assert_equal :unreadable, assert_raises(Provider::Pluggy::Error) { get_item }.error_type
    end
  end

  test "Pluggy that cannot be reached is an error of its own, from any request" do
    [ SocketError, Net::ReadTimeout, EOFError, OpenSSL::SSL::SSLError ].each do |error_class|
      stub_request(:get, "#{API}/items/item-1").to_raise(error_class)
      assert_equal :network_error, assert_raises(Provider::Pluggy::Error) { get_item }.error_type, error_class.name
    end

    stub_request(:post, "#{API}/auth").to_timeout
    error = assert_raises(Provider::Pluggy::Error) { get_item }
    assert_equal [ :network_error, I18n.t("pluggy_items.api_errors.network_error") ], [ error.error_type, error.message ]
  end

  test "a sync waits as long as Pluggy asks when it is rate-limited, and asks again" do
    stub_request(:get, "#{API}/items/item-1").to_return(
      json_response(status: 429, body: {}, headers: { "Retry-After" => "7" }),
      json_response(body: { id: "item-1" })
    )
    provider = client(retries: true)
    provider.expects(:sleep).with(7).once

    assert_equal "item-1", provider.get_item[:id]
  end

  test "a sync asks again when Pluggy fails or cannot be reached" do
    stub_request(:get, "#{API}/items/item-1").to_return(json_response(status: 502, body: {})).then
                                              .to_timeout.then.to_return(json_response(body: { id: "item-1" }))
    provider = client(retries: true)
    provider.expects(:sleep).with(2).once
    provider.expects(:sleep).with(4).once

    assert_equal "item-1", provider.get_item[:id]
  end

  test "a sync gives up after its retries, waiting at most a minute each time" do
    item = stub_api("/items/item-1", status: 429, body: {}, response_headers: { "Retry-After" => "3600" })
    provider = client(retries: true)
    provider.expects(:sleep).with(60).twice

    assert_equal :rate_limited, assert_raises(Provider::Pluggy::Error) { provider.get_item }.error_type
    assert_requested item, times: 3
  end

  test "a request that answers a click fails at once" do
    [ 429, 502 ].each do |status|
      WebMock.reset_executed_requests!
      item = stub_api("/items/item-1", status: status, body: {}, response_headers: { "Retry-After" => "60" })
      provider = client
      provider.expects(:sleep).never

      assert_raises(Provider::Pluggy::Error) { provider.get_item }
      assert_requested item, times: 1
    end
  end

  test "a request Pluggy refuses is not sent again" do
    item = stub_api("/items/item-1", status: 404, body: {})
    provider = client(retries: true)
    provider.expects(:sleep).never

    assert_raises(Provider::Pluggy::Error) { provider.get_item }
    assert_requested item, times: 1
  end

  # Items and accounts

  test "an Item ID cannot reach another path" do
    item = stub_api("/items/..%2Faccounts%3Fa%3D1", body: { id: "x" })

    client(item_id: "../accounts?a=1").get_item
    assert_requested item
  end

  test "accounts are read from every page" do
    stub_api("/accounts", query: { itemId: "item-1", page: 1, pageSize: 500 }, body: { totalPages: 2, results: [ { id: "a1" } ] })
    stub_api("/accounts", query: { itemId: "item-1", page: 2, pageSize: 500 }, body: { totalPages: 2, results: [ { id: "a2" } ] })

    assert_equal %w[a1 a2], get_accounts.pluck(:id)
  end

  test "a page of accounts without its list fails instead of ending the list" do
    stub_api("/accounts", query: { itemId: "item-1", page: 1, pageSize: 500 }, body: { totalPages: 2, results: [ { id: "a1" } ] })
    stub_api("/accounts", query: { itemId: "item-1", page: 2, pageSize: 500 }, body: {})

    assert_equal :incomplete_pagination, assert_raises(Provider::Pluggy::Error) { get_accounts }.error_type
  end

  # Transactions

  test "transactions follow the cursor until there is none, however Pluggy writes it" do
    [ "c1", "?accountId=acc&after=c1", "#{API}/v2/transactions?accountId=acc&after=c1" ].each do |next_page|
      stub_transactions({}, results: [ { id: "t1" } ], next: next_page)
      stub_transactions({ after: "c1" }, results: [ { id: "t2" } ], next: nil)

      assert_equal %w[t1 t2], get_transactions.pluck(:id), next_page
    end
  end

  test "transactions can be read from a date, on every page" do
    stub_transactions({ dateFrom: "2026-10-01" }, results: [ { id: "t1" } ], next: "c1")
    stub_transactions({ dateFrom: "2026-10-01", after: "c1" }, results: [ { id: "t2" } ], next: nil)

    assert_equal %w[t1 t2], get_transactions(date_from: Date.new(2026, 10, 1)).pluck(:id)
  end

  test "transactions can be read by when Pluggy stored them" do
    stub_transactions({ createdAtFrom: "2026-10-01T13:00:00.000Z" }, results: [ { id: "t1", date: "2026-03-20" } ], next: nil)

    assert_equal %w[t1], get_transactions(created_from: Time.utc(2026, 10, 1, 13)).pluck(:id)
  end

  test "a page of transactions without its list fails instead of ending the history" do
    stub_transactions({}, results: [ { id: "t1" } ], next: "c1")
    stub_transactions({ after: "c1" }, {})

    assert_equal :incomplete_pagination, assert_raises(Provider::Pluggy::Error) { get_transactions }.error_type
  end

  test "a cursor that repeats fails instead of passing for the whole history" do
    stub_transactions({}, results: [ { id: "t1" } ], next: "c1")
    stub_transactions({ after: "c1" }, results: [ { id: "t1" } ], next: "c1")

    assert_equal :incomplete_pagination, assert_raises(Provider::Pluggy::Error) { get_transactions }.error_type
  end

  test "a next page without a cursor fails instead of ending the history" do
    stub_transactions({}, results: [ { id: "t1" } ], next: "?accountId=acc")

    assert_equal :incomplete_pagination, assert_raises(Provider::Pluggy::Error) { get_transactions }.error_type
  end

  test "a history longer than the page limit fails instead of being cut" do
    stub_const(Provider::Pluggy, :MAX_TRANSACTION_PAGES, 2) do
      stub_transactions({}, results: [], next: "c1")
      stub_transactions({ after: "c1" }, results: [], next: "c2")

      assert_equal :incomplete_pagination, assert_raises(Provider::Pluggy::Error) { get_transactions }.error_type
    end
  end

  test "an item is deleted, whether or not Pluggy answers with a body" do
    [ { body: { count: 1 } }, { status: 204, body: nil } ].each do |answer|
      stub_api("/items/item-1", verb: :delete, **answer)
      assert_nothing_raised { client.delete_item }
    end
    assert_requested :delete, "#{API}/items/item-1", times: 2
  end

  test "a token to reconnect carries the item" do
    token = stub_api("/connect_token", verb: :post, body: { accessToken: "connect-1" }, headers: { "X-API-KEY" => "key-1" })
      .with(body: { itemId: "item-1", options: { clientUserId: "pluggy_family" } }.to_json)

    client.connect_token(client_user_id: "pluggy_family", reconnect: true)
    assert_requested token
  end

  test "a token for Pluggy Connect names the family its items will belong to" do
    token = stub_api("/connect_token", verb: :post, body: { accessToken: "connect-1" }, headers: { "X-API-KEY" => "key-1" })
      .with(body: { options: { clientUserId: "pluggy_family" } }.to_json)

    assert_equal "connect-1", client.connect_token(client_user_id: "pluggy_family")
    assert_requested token

    stub_api("/connect_token", verb: :post, body: {})
    assert_raises(Provider::Pluggy::Error) { client.connect_token(client_user_id: "pluggy_family") }
  end

  private

    def client(item_id: "item-1", **options)
      Provider::Pluggy.new(item_id: item_id, **CREDENTIALS, **options)
    end

    def get_item
      client.get_item
    end

    def get_accounts
      client.get_accounts
    end

    def get_transactions(**options)
      client.get_account_transactions(account_id: "acc", **options)
    end

    def stub_auth(*responses)
      stub_request(:post, "#{API}/auth").to_return(*responses.map { |response| json_response(**response) })
    end

    def stub_api(path, body:, verb: :get, status: 200, headers: {}, query: nil, response_headers: {})
      request = stub_request(verb, "#{API}#{path}")
      request = request.with({ headers: headers.presence, query: query }.compact) if headers.any? || query
      request.to_return(json_response(status: status, body: body, headers: response_headers))
    end

    def stub_transactions(query, page)
      stub_api("/v2/transactions", query: { accountId: "acc", **query }, body: page)
    end

    def json_response(body:, status: 200, headers: {})
      { status: status, body: body.to_json, headers: { "Content-Type" => "application/json" }.merge(headers) }
    end

    def with_base_url(url)
      original = Rails.configuration.x.pluggy.base_url
      Rails.configuration.x.pluggy.base_url = url
      yield
    ensure
      Rails.configuration.x.pluggy.base_url = original
    end
end
