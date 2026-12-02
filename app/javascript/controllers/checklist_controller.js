import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["checkbox", "progress"]
  static values = { storageKey: String }

  connect() {
    this.restore()
    this.updateProgress()
  }

  toggle() {
    this.save()
    this.updateProgress()
  }

  reset() {
    this.checkboxTargets.forEach((cb) => { cb.checked = false })
    this.save()
    this.updateProgress()
  }

  restore() {
    try {
      const saved = JSON.parse(localStorage.getItem(this.storageKeyValue) || "[]")
      this.checkboxTargets.forEach((cb, idx) => {
        cb.checked = Boolean(saved[idx])
      })
    } catch {
      // ignore storage errors
    }
  }

  save() {
    try {
      const state = this.checkboxTargets.map((cb) => cb.checked)
      localStorage.setItem(this.storageKeyValue, JSON.stringify(state))
    } catch {
      // ignore storage errors
    }
  }

  updateProgress() {
    if (!this.hasProgressTarget) return
    const total = this.checkboxTargets.length
    const checked = this.checkboxTargets.filter((cb) => cb.checked).length
    this.progressTarget.textContent = `${checked}/${total} verified`
  }
}
