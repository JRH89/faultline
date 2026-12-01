module ApplicationHelper
  def severity_badge_classes(severity)
    case severity.to_s
    when "sev1"
      "bg-red-500/15 text-red-300 border-red-500/30"
    when "sev2"
      "bg-amber-500/15 text-amber-300 border-amber-500/30"
    when "sev3"
      "bg-sky-500/15 text-sky-300 border-sky-500/30"
    else
      "bg-zinc-800 text-zinc-300 border-zinc-700"
    end
  end

  def status_badge_classes(status)
    case status.to_s
    when "completed", "approved", "resolved", "ready", "ok", "verified"
      "bg-emerald-500/15 text-emerald-300 border-emerald-500/30"
    when "running", "verifying", "investigating", "queued"
      "bg-sky-500/15 text-sky-300 border-sky-500/30"
    when "draft_ready", "draft", "pending", "unverified"
      "bg-amber-500/15 text-amber-300 border-amber-500/30"
    when "failed", "denied", "error", "cancelled"
      "bg-red-500/15 text-red-300 border-red-500/30"
    else
      "bg-zinc-800 text-zinc-300 border-zinc-700"
    end
  end

  def citations_for_claim(run, claim_type, claim_index)
    run.citations.select { |c| c.claim_type == claim_type && c.claim_index == claim_index }
  end
end
