require "ipaddr"
require "resolv"
require "uri"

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
      IPAddr.new("::1/128"),
      IPAddr.new("fc00::/7"),
      IPAddr.new("fe80::/10")
    ].freeze

    def self.validate_url!(url_string)
      uri = URI.parse(url_string.to_s)
      unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
        raise BlockedAddressError, "Only HTTP(S) endpoints are permitted"
      end

      raise BlockedAddressError, "Endpoint host is missing" if uri.host.blank?

      return uri if allow_local_mcp?

      addresses = Resolv.getaddresses(uri.host)
      raise BlockedAddressError, "Could not resolve host #{uri.host}" if addresses.empty?

      addresses.each do |addr|
        ip = IPAddr.new(addr)
        if BLOCKED_RANGES.any? { |range| range.include?(ip) }
          raise BlockedAddressError, "Blocked private/internal IP address #{addr} for host #{uri.host}"
        end
      end

      uri
    rescue URI::InvalidURIError => e
      raise BlockedAddressError, "Invalid URL: #{e.message}"
    end

    def self.allow_local_mcp?
      !Rails.env.production? && ENV["FAULTLINE_ALLOW_LOCAL_MCP"] == "true"
    end
  end
end
