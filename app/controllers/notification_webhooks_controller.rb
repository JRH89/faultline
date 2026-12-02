class NotificationWebhooksController < ApplicationController
  def create
    events = Array(params[:events]).presence || [ "investigation.completed", "runbook.approved" ]
    webhook = current_workspace.notification_webhooks.new(webhook_params.merge(events: events))

    if webhook.save
      AuditEvent.record!(
        workspace: current_workspace,
        actor: current_user,
        action: "notification_webhook.created",
        resource: webhook,
        metadata: { name: webhook.name, webhook_type: webhook.webhook_type, events: webhook.events }
      )
      redirect_to settings_path, notice: "Notification webhook '#{webhook.name}' added."
    else
      redirect_to settings_path, alert: webhook.errors.full_messages.to_sentence
    end
  end

  def update
    webhook = current_workspace.notification_webhooks.find(params[:id])
    webhook.update!(enabled: !webhook.enabled?)
    redirect_to settings_path, notice: "Webhook '#{webhook.name}' #{webhook.enabled? ? 'enabled' : 'disabled'}."
  end

  def test_delivery
    webhook = current_workspace.notification_webhooks.find(params[:id])
    Notifications::DeliverJob.perform_now(
      webhook.id,
      "webhook.test",
      { "message" => "Test notification from Faultline workspace #{current_workspace.name}." }
    )
    webhook.reload
    if webhook.last_error.blank?
      redirect_to settings_path, notice: "Test notification delivered to '#{webhook.name}'."
    else
      redirect_to settings_path, alert: "Delivery failed: #{webhook.last_error}"
    end
  end

  def destroy
    webhook = current_workspace.notification_webhooks.find(params[:id])
    webhook.destroy!
    redirect_to settings_path, notice: "Notification webhook '#{webhook.name}' removed."
  end

  private

  def webhook_params
    params.require(:notification_webhook).permit(:name, :webhook_type, :endpoint_url, :signing_secret)
  end
end
