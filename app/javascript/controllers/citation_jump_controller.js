import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  jump(event) {
    const targetId = event.currentTarget.dataset.targetId
    if (!targetId) return

    const el = document.getElementById(targetId)
    if (!el) return

    if (el.tagName === "DETAILS") {
      el.open = true
    } else {
      const details = el.querySelector("details")
      if (details) details.open = true
    }

    el.scrollIntoView({ behavior: "smooth", block: "center" })
    el.classList.add("ring-2", "ring-emerald-400")
    setTimeout(() => {
      el.classList.remove("ring-2", "ring-emerald-400")
    }, 1800)
  }
}
