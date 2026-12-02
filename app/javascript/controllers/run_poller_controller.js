import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { active: Boolean, interval: { type: Number, default: 2500 } }

  connect() {
    if (this.activeValue) {
      this.timer = setInterval(() => {
        if (window.Turbo) {
          window.Turbo.visit(window.location.href, { action: "replace" })
        } else {
          window.location.reload()
        }
      }, this.intervalValue)
    }
  }

  disconnect() {
    if (this.timer) clearInterval(this.timer)
  }
}
