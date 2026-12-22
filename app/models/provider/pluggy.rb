# frozen_string_literal: true

# Client for the Pluggy API (pluggy.ai), which reads Brazilian banks through
# Open Finance: an item (one bank connection), its accounts and their
# transactions, and the token Pluggy Connect opens with.
#
# POST /auth trades a client id and secret for an API key that lasts 2 hours
# and goes in the X-API-KEY header. The key is cached per pair of credentials,
# and asked for again once when Pluggy answers 401.
class Provider::Pluggy
  include HTTParty
  extend SslConfigurable

  API_KEY_TTL = 2.hours # /auth does not say when the key expires
  PAGE_SIZE = 500
  # A list longer than this is taken for a cursor that never ends.
  MAX_TRANSACTION_PAGES = 200
  # Pluggy limits each endpoint per minute and answers 429 with a Retry-After
  # of 60 seconds (docs.pluggy.ai, rate limits). A rate-limited request waits
  # that long and is sent again, at most this many times.
  RATE_LIMIT_RETRIES = 2
  MAX_RATE_LIMIT_WAIT = 60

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

  # Concurrent first callers share one /auth request.
  @api_key_mutex = Mutex.new

  class << self
    def get_item(item_id:, client_id:, client_secret:)
      request("/items/#{CGI.escape(item_id.to_s)}", client_id:, client_secret:)
    end

    # Accounts are paginated by page number.
    def get_accounts(item_id:, client_id:, client_secret:)
      results = []
      page = 1
      loop do
        data = request("/accounts", client_id:, client_secret:, query: { itemId: item_id, page: page, pageSize: PAGE_SIZE })
        results += rows_of(data, "accounts of item #{item_id}")
        return results if page >= data[:totalPages].to_i

        page += 1
      end
    end

    # Transactions are paginated by cursor: each page's `next` leads to the
    # one after it, and is null on the last. A cursor that repeats, or a list
    # longer than MAX_TRANSACTION_PAGES, raises instead of returning part of
    # the history as if it were all of it.
    def get_account_transactions(account_id:, client_id:, client_secret:, date_from: nil)
      description = "transactions of account #{account_id}"
      results = []
      seen_cursors = Set.new
      query = { accountId: account_id, dateFrom: date_from&.iso8601 }.compact

      MAX_TRANSACTION_PAGES.times do
        page = request("/v2/transactions", client_id:, client_secret:, query: query)
        results += rows_of(page, description)
        cursor = cursor_from(page[:next])
        return results if cursor.nil?
        raise incomplete("Pluggy repeated a cursor while reading #{description}") unless seen_cursors.add?(cursor)

        query = query.merge(after: cursor)
      end
      raise incomplete("Pluggy has more than #{MAX_TRANSACTION_PAGES} pages of #{description}")
    end

    # Pluggy also erases the bank login it keeps and revokes the consent.
    def delete_item(item_id:, client_id:, client_secret:)
      request("/items/#{CGI.escape(item_id.to_s)}", verb: :delete, client_id:, client_secret:)
    end

    # The token Pluggy Connect opens with. The items it creates carry
    # `client_user_id`, which tells whose they are. With `item_id`, it logs in
    # to that item's bank again instead of creating one.
    def connect_token(client_id:, client_secret:, client_user_id:, item_id: nil)
      body = { itemId: item_id, options: { clientUserId: client_user_id } }.compact
      data = request("/connect_token", verb: :post, client_id:, client_secret:, body: body.to_json)
      data[:accessToken].presence || raise(Error.new("Pluggy connect_token returned no accessToken", :fetch_failed))
    end

    # Every request carries the client secret or the API key, so a base URL
    # that is not HTTPS is refused unless it is on this machine.
    def base_url
      url = Rails.configuration.x.pluggy.base_url
      uri = URI.parse(url)
      return url if uri.scheme == "https" || uri.host.in?(LOOPBACK_HOSTS)

      raise ConfigurationError.new("PLUGGY_API_BASE_URL must use HTTPS", :configuration)
    rescue URI::InvalidURIError
      raise ConfigurationError.new("PLUGGY_API_BASE_URL is not a URL", :configuration)
    end

    private

      # A request with the cached API key. A GET, which is what a sync sends,
      # waits out a rate limit; the others are answers to a user's click.
      def request(path, client_id:, client_secret:, verb: :get, **options)
        attempts = 0
        begin
          request_with_fresh_key(verb, path, client_id:, client_secret:, **options)
        rescue Error => e
          raise unless verb == :get && e.error_type == :rate_limited && attempts < RATE_LIMIT_RETRIES

          attempts += 1
          wait = e.retry_after.to_i.clamp(1, MAX_RATE_LIMIT_WAIT)
          Rails.logger.warn("Pluggy rate-limited GET #{path}; retrying in #{wait}s (#{attempts}/#{RATE_LIMIT_RETRIES})")
          wait_for_rate_limit(wait)
          retry
        end
      end

      # A 401 here means the cached key stopped working. Wrong credentials
      # fail in #api_key with another error type, and are not tried again.
      def request_with_fresh_key(verb, path, client_id:, client_secret:, **options)
        request_with_key(verb, path, api_key(client_id:, client_secret:), **options)
      rescue AuthenticationError => e
        raise unless e.error_type == :unauthorized

        request_with_key(verb, path, api_key(client_id:, client_secret:, force: true), **options)
      end

      def request_with_key(verb, path, key, **options)
        handle_response(public_send(verb, "#{base_url}#{path}", headers: headers_with("X-API-KEY" => key), **options))
      end

      # The API key for these credentials. `force` asks for a new one even
      # when one is cached.
      def api_key(client_id:, client_secret:, force: false)
        cache_key = "pluggy_api_key/#{Digest::SHA256.hexdigest("#{client_id}:#{client_secret}")}"
        cached = Rails.cache.read(cache_key) unless force
        return cached if cached

        @api_key_mutex.synchronize do
          # Another thread may have stored it while this one waited.
          cached = Rails.cache.read(cache_key) unless force
          return cached if cached

          request_api_key(client_id, client_secret).tap do |key|
            Rails.cache.write(cache_key, key, expires_in: API_KEY_TTL)
          end
        end
      end

      def request_api_key(client_id, client_secret)
        response = post("#{base_url}/auth", headers: headers_with, body: { clientId: client_id, clientSecret: client_secret }.to_json)
        raise_credentials_error(response) if response.code.in?([ 400, 401 ])

        handle_response(response)[:apiKey].presence ||
          raise(AuthenticationError.new("Pluggy auth returned no apiKey", :unauthorized))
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
        raise AuthenticationError.new(I18n.t("pluggy_items.api_errors.unauthorized"), :invalid_credentials)
      end

      # An error's message can reach the user, so it is a short sentence in
      # their language; Pluggy's own explanation goes to the log.
      def handle_response(response)
        return {} if response.code == 204
        return decoded(response) || raise(unreadable(response)) if response.code.in?([ 200, 201 ])

        error_type = ERROR_TYPES.fetch(response.code, :fetch_failed)
        Rails.logger.warn("Pluggy request failed (#{response.code}): #{response.body.to_s.truncate(500)}")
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
        Error.new(I18n.t("pluggy_items.api_errors.fetch_failed", status: response.code), :fetch_failed)
      end

      def rows_of(page, description)
        rows = page[:results]
        rows.is_a?(Array) ? rows : raise(incomplete("Pluggy sent a page without results while reading #{description}"))
      end

      def incomplete(message)
        Error.new(message, :incomplete_pagination)
      end

      # `next` comes as a bare cursor, as "?after=..." or as a whole URL
      # ending in it. Sent back as it came, a URL would not advance the list;
      # one without a cursor says there is more without saying where.
      def cursor_from(next_page)
        return if next_page.blank?

        _path, query = next_page.to_s.split("?", 2)
        return next_page.to_s unless query

        Rack::Utils.parse_query(query)["after"].presence || raise(incomplete("Pluggy sent a next page without a cursor"))
      end

      def headers_with(extra = {})
        { "Content-Type" => "application/json", "User-Agent" => "Sure Finance Pluggy Client" }.merge(extra)
      end

      def wait_for_rate_limit(seconds)
        sleep(seconds)
      end
  end
end
