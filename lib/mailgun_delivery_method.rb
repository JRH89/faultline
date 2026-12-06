require "net/http"
require "uri"

class MailgunDeliveryMethod
  def initialize(settings = {})
    @api_key = settings[:api_key] || ENV["MAILGUN_API_KEY"]
    @domain = settings[:domain] || ENV["MAILGUN_DOMAIN"]
    @region = (settings[:region] || ENV["MAILGUN_REGION"]).to_s.downcase
  end

  def deliver!(mail)
    raise "MAILGUN_API_KEY and MAILGUN_DOMAIN must be configured" if @api_key.blank? || @domain.blank?

    host = @region == "eu" ? "api.eu.mailgun.net" : "api.mailgun.net"
    uri = URI("https://#{host}/v3/#{@domain}/messages")

    req = Net::HTTP::Post.new(uri)
    req.basic_auth("api", @api_key)

    form = {
      "from" => Array(mail.from).first.to_s,
      "to" => Array(mail.to).join(", "),
      "subject" => mail.subject.to_s
    }
    if mail.multipart?
      form["text"] = mail.text_part.body.decoded if mail.text_part
      form["html"] = mail.html_part.body.decoded if mail.html_part
    elsif mail.content_type.to_s.include?("text/html")
      form["html"] = mail.body.decoded
    else
      form["text"] = mail.body.decoded
    end

    req.set_form_data(form)
    res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 15) do |http|
      http.request(req)
    end

    unless res.is_a?(Net::HTTPSuccess)
      raise "Mailgun delivery failed (#{res.code}): #{res.body.to_s.truncate(300)}"
    end

    res
  end
end
