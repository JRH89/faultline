module Notifications
  class Dispatcher
    def self.dispatch(workspace:, event:, payload:)
      workspace.notification_webhooks.enabled.each do |webhook|
        next unless webhook.subscribed_to?(event)

        Notifications::DeliverJob.perform_later(webhook.id, event.to_s, payload)
      end
    end
  end
end
