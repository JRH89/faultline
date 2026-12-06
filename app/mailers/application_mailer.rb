class ApplicationMailer < ActionMailer::Base
  default from: -> { ENV.fetch("MAILER_FROM", "Faultline <noreply@codefrontlabs.com>") }
  layout "mailer"
end
