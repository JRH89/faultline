require "ipaddr"
require "resolv"
require "uri"
require "net/http"

module Mcp
  class SsrfGuard
    class BlockedAddressError < StandardError; end

    BLOCKED_RANGES = [
      IPAddr.new("0.0.0.0/8"),
      IPAddr.new("10.0.0.0/8"),
      IPAddr.new("100.64.0.0/10"),
      IPAddr.new("127.0.0.0/8"),
      IPAddr.new("169.254.0.0/16"),
      IPAddr.new("172.16.0.0/12"),
      IPAddr.new("192.168.0.0/16"),
      IPAddr.new("198.18.0.0/15"),
      IPAddr.new("224.0.0.0/4"),
      IPAddr.new("240.0.0.0/4"),
      IPAddr.new("::/128"),
      IPAddr.new("::1/128"),
      IPAddr.new("fc00::/7"),
      IPAddr.new("fe80::/10")
    ].freeze

    def self.validate_url!(url_string)
      resolve!(url_string).first
    end

    # Validates the URL and returns [uri, address]. Callers must connect to the
    # returned address (Net::HTTP#ipaddr=) rather than resolving the host again,
    # otherwise a DNS-rebinding host could pass validation and then point at an
    # internal address. address is nil only when local MCP is explicitly allowed.
    def self.resolve!(url_string)
      uri = URI.parse(url_string.to_s)
      unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
        raise BlockedAddressError, "Only HTTP(S) endpoints are permitted"
      end

      raise BlockedAddressError, "Endpoint host is missing" if uri.host.blank?

      return [ uri, nil ] if allow_local_mcp?

      addresses = Resolv.getaddresses(uri.host)
      raise BlockedAddressError, "Could not resolve host #{uri.host}" if addresses.empty?

      addresses.each do |addr|
        raise BlockedAddressError, "Blocked private/internal IP address #{addr} for host #{uri.host}" if blocked?(addr)
      end

      [ uri, addresses.first ]
    rescue URI::InvalidURIError, IPAddr::InvalidAddressError => e
      raise BlockedAddressError, "Invalid URL: #{e.message}"
    end

    def self.blocked?(address)
      ip = IPAddr.new(address.to_s)
      # Treat IPv4-mapped IPv6 (::ffff:127.0.0.1) as the IPv4 address it maps to.
      ip = ip.native if ip.ipv6?
      BLOCKED_RANGES.any? { |range| range.family == ip.family && range.include?(ip) }
    end

    # Builds a Net::HTTP pinned to the validated address.
    def self.http_for(url_string, timeout:)
      uri, address = resolve!(url_string)
      http = Net::HTTP.new(uri.host, uri.port)
      http.ipaddr = address if address
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = timeout
      http.read_timeout = timeout
      [ uri, http ]
    end

    def self.allow_local_mcp?
      !Rails.env.production? && ENV["FAULTLINE_ALLOW_LOCAL_MCP"] == "true"
    end
  end
end
