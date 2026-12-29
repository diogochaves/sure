# frozen_string_literal: true

# Client for the Pluggy API (pluggy.ai), which reads Brazilian banks through
# Open Finance: an item (one bank connection), its accounts and their
# transactions, and the token Pluggy Connect opens with. It is made for one
# item, with the credentials that read it.
#
# POST /auth trades the client id and secret for an API key that lasts 2 hours
# and goes in the X-API-KEY header. The key lives as long as the client does,
# and is asked for again once when Pluggy answers 401.
class Provider::Pluggy
  include HTTParty
  extend SslConfigurable

  PAGE_SIZE = 500
  # A list longer than this is taken for a cursor that never ends.
  MAX_TRANSACTION_PAGES = 200
  # A sync sends a request again when Pluggy limits it, fails or cannot be
  # reached. Pluggy answers 429 with a Retry-After of 60 seconds.
  MAX_RETRIES = 2
  INITIAL_RETRY_DELAY = 2 # seconds
  MAX_RATE_LIMIT_WAIT = 60 # seconds
  RETRYABLE_ERROR_TYPES = %i[rate_limited server_error network_error].freeze

  LOOPBACK_HOSTS = %w[localhost 127.0.0.1 ::1 [::1]].freeze
  ERROR_TYPES = { 400 => :bad_request, 401 => :unauthorized, 403 => :access_forbidden, 404 => :not_found, 429 => :rate_limited }.freeze

  default_options.merge!({ timeout: 120 }.merge(httparty_ssl_options))

  class Error < StandardError
    attr_reader :error_type, :retry_after

    def initialize(message, error_type = :unknown, retry_after: nil)
      super(message)
      @error_type = error_type
      @retry_after = retry_after
    end
  end
  class ConfigurationError < Error; end
  class AuthenticationError < Error; end

  # @param retries [Boolean] waits and tries again, up to minutes. Only for a
  #   sync: a request that answers a click fails at once instead.
  def initialize(client_id:, client_secret:, item_id: nil, retries: false)
    @client_id = client_id
    @client_secret = client_secret
    @item_id = item_id
    @retries = retries
  end

  def get_item
    get(item_path)
  end

  # Accounts are paginated by page number.
  def get_accounts
    results = []
    page = 1
    loop do
      data = get("/accounts", query: { itemId: item_id, page: page, pageSize: PAGE_SIZE })
      results += rows_of(data, "accounts")
      return results if page >= data[:totalPages].to_i

      page += 1
    end
  end

  # Transactions are paginated by cursor: each page's `next` leads to the
  # one after it, and is null on the last. A cursor that repeats, or a list
  # longer than MAX_TRANSACTION_PAGES, raises instead of returning part of
  # the history as if it were all of it.
  #
  # @param date_from [Date, nil] only transactions dated from this day on
  # @param created_from [Time, nil] only those Pluggy stored from this moment
  #   on, whatever their date. Pluggy does not take both at once.
  def get_account_transactions(account_id:, date_from: nil, created_from: nil)
    results = []
    seen_cursors = Set.new
    query = { accountId: account_id, dateFrom: date_from&.iso8601, createdAtFrom: created_from&.utc&.iso8601(3) }.compact

    MAX_TRANSACTION_PAGES.times do
      page = get("/v2/transactions", query: query)
      results += rows_of(page, "transactions")
      cursor = cursor_from(page[:next])
      return results if cursor.nil?
      raise incomplete("a transactions cursor came twice") unless seen_cursors.add?(cursor)

      query = query.merge(after: cursor)
    end
    raise incomplete("more than #{MAX_TRANSACTION_PAGES} pages of transactions")
  end

  # Pluggy also erases the bank login it keeps and revokes the consent.
  def delete_item
    request_with_fresh_key(:delete, item_path)
  end

  # The token Pluggy Connect opens with. The items it creates carry
  # `client_user_id`, which tells whose they are.
  # @param reconnect [Boolean] logs in to this item's bank again instead of
  #   creating another item
  def connect_token(client_user_id:, reconnect: false)
    body = { itemId: (item_id if reconnect), options: { clientUserId: client_user_id } }.compact
    data = request_with_fresh_key(:post, "/connect_token", body: body.to_json)
    data[:accessToken].presence || raise(Error.new(I18n.t("pluggy_items.api_errors.unreadable"), :unreadable))
  end

  # Every request carries the client secret or the API key, so a base URL
  # that is not HTTPS is refused unless it is on this machine.
  def self.base_url
    url = Rails.configuration.x.pluggy.base_url
    uri = URI.parse(url)
    return url if uri.scheme == "https" || uri.host.in?(LOOPBACK_HOSTS)

    raise ConfigurationError.new("PLUGGY_API_BASE_URL must use HTTPS", :configuration)
  rescue URI::InvalidURIError
    raise ConfigurationError.new("PLUGGY_API_BASE_URL is not a URL", :configuration)
  end

  private

    attr_reader :client_id, :client_secret, :item_id

    def item_path
      "/items/#{CGI.escape(item_id.to_s)}"
    end

    def get(path, query: nil)
      with_retries(path) { request_with_fresh_key(:get, path, query: query) }
    end

    def with_retries(path)
      attempts = 0
      begin
        yield
      rescue Error => e
        raise unless @retries && e.error_type.in?(RETRYABLE_ERROR_TYPES) && attempts < MAX_RETRIES

        attempts += 1
        wait = e.error_type == :rate_limited ? e.retry_after.to_i.clamp(1, MAX_RATE_LIMIT_WAIT) : INITIAL_RETRY_DELAY**attempts
        Rails.logger.warn("Pluggy GET #{path} failed (#{e.error_type}); trying again in #{wait}s (#{attempts}/#{MAX_RETRIES})")
        sleep(wait)
        retry
      end
    end

    # A 401 here means the key stopped working, so one more is asked for.
    def request_with_fresh_key(verb, path, **options)
      key = api_key
      begin
        request_with_key(verb, path, key, **options)
      rescue AuthenticationError => e
        raise unless e.error_type == :unauthorized

        @api_key = nil
        request_with_key(verb, path, api_key, **options)
      end
    end

    def request_with_key(verb, path, key, **options)
      handle_response(send_request(verb, path, headers: headers_with("X-API-KEY" => key), **options))
    end

    def api_key
      @api_key ||= request_api_key
    end

    def request_api_key
      response = send_request(:post, "/auth", headers: headers_with, body: { clientId: client_id, clientSecret: client_secret }.to_json)
      raise_credentials_error(response) if response.code.in?([ 400, 401 ])

      handle_response(response)[:apiKey].presence ||
        raise(AuthenticationError.new(I18n.t("pluggy_items.api_errors.unauthorized"), :unauthorized))
    end

    # Pluggy that cannot be reached is an error like any other here. The log
    # gets only its class: the message can hold the whole URL.
    def send_request(verb, path, **options)
      self.class.public_send(verb, "#{self.class.base_url}#{path}", **options)
    rescue *Provider::HttpTransport::TRANSPORT_ERRORS => e
      Rails.logger.warn("Pluggy could not be reached (#{e.class})")
      raise Error.new(I18n.t("pluggy_items.api_errors.network_error"), :network_error)
    end

    # Wrong credentials answer 400 or 401. A secret lives 180 days, then
    # answers 401 with CLIENT_SECRET_EXPIRED: the user has to generate a new
    # one, not check the one typed.
    def raise_credentials_error(response)
      code = (decoded(response) || {})[:codeDescription].to_s
      Rails.logger.warn("Pluggy /auth refused the client keys (#{response.code} #{code.presence || 'no code'})")
      if code == "CLIENT_SECRET_EXPIRED"
        raise AuthenticationError.new(I18n.t("pluggy_items.api_errors.client_secret_expired"), :client_secret_expired)
      end
      raise AuthenticationError.new(I18n.t("pluggy_items.api_errors.unauthorized"), :unauthorized)
    end

    # An error's message can reach the user, so it is a short sentence in
    # their language. Pluggy's own reason goes to the log, without the rest of
    # the body.
    def handle_response(response)
      return {} if response.code == 204
      return decoded(response) || raise(unreadable(response)) if response.code.in?([ 200, 201 ])

      error_type = ERROR_TYPES.fetch(response.code) { response.code >= 500 ? :server_error : :fetch_failed }
      reason = (decoded(response) || {}).slice(:codeDescription, :message).values.compact_blank.join(": ")
      Rails.logger.warn("Pluggy request failed (#{response.code}): #{reason.truncate(200)}")
      message = I18n.t("pluggy_items.api_errors.#{error_type}", status: response.code)
      case error_type
      when :unauthorized, :access_forbidden then raise AuthenticationError.new(message, error_type)
      when :rate_limited then raise Error.new(message, error_type, retry_after: response.headers["retry-after"].presence || MAX_RATE_LIMIT_WAIT)
      else raise Error.new(message, error_type)
      end
    end

    # The body as a hash, or nil when it is empty or not JSON.
    def decoded(response)
      body = response.parsed_response
      body = JSON.parse(body) if body.is_a?(String)
      body.with_indifferent_access if body.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end

    # A success that cannot be read is a failure: taken as empty, it would
    # end a list early and pass for a complete one.
    def unreadable(response)
      Rails.logger.warn("Pluggy answered #{response.code} with a body that is not a JSON object")
      Error.new(I18n.t("pluggy_items.api_errors.unreadable"), :unreadable)
    end

    def rows_of(page, list)
      rows = page[:results]
      rows.is_a?(Array) ? rows : raise(incomplete("a page of #{list} came without its list"))
    end

    def incomplete(reason)
      Rails.logger.warn("Pluggy sent an incomplete list: #{reason}")
      Error.new(I18n.t("pluggy_items.api_errors.unreadable"), :incomplete_pagination)
    end

    # `next` comes as a bare cursor, as "?after=..." or as a whole URL
    # ending in it. Sent back as it came, a URL would not advance the list;
    # one without a cursor says there is more without saying where.
    def cursor_from(next_page)
      return if next_page.blank?

      _path, query = next_page.to_s.split("?", 2)
      return next_page.to_s unless query

      Rack::Utils.parse_query(query)["after"].presence || raise(incomplete("a next page came without a cursor"))
    end

    def headers_with(extra = {})
      { "Content-Type" => "application/json", "User-Agent" => "Sure Finance Pluggy Client" }.merge(extra)
    end
end
