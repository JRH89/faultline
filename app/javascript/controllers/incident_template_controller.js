import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["title", "severity", "rawInput"]

  apply(event) {
    const btn = event.currentTarget
    this.titleTarget.value = btn.dataset.title || ""
    this.severityTarget.value = btn.dataset.severity || "sev2"
    this.rawInputTarget.value = btn.dataset.rawInput || ""
    this.titleTarget.focus()
  }
}
