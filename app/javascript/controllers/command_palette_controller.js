import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["modal", "input", "results"]

  connect() {
    this.handleKeydown = this.onKeydown.bind(this)
    window.addEventListener("keydown", this.handleKeydown)
  }

  disconnect() {
    window.removeEventListener("keydown", this.handleKeydown)
  }

  onKeydown(event) {
    if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
      event.preventDefault()
      this.open()
    } else if (event.key === "Escape" && !this.modalTarget.classList.contains("hidden")) {
      this.close()
    }
  }

  open() {
    this.modalTarget.classList.remove("hidden")
    this.inputTarget.focus()
    this.inputTarget.select()
    this.fetchResults(this.inputTarget.value)
  }

  close() {
    this.modalTarget.classList.add("hidden")
  }

  backdropClick(event) {
    if (event.target === this.modalTarget) this.close()
  }

  search() {
    clearTimeout(this.debounceTimer)
    this.debounceTimer = setTimeout(() => {
      this.fetchResults(this.inputTarget.value)
    }, 150)
  }

  async fetchResults(query) {
    try {
      const resp = await fetch(`/search?q=${encodeURIComponent(query)}`, { headers: { Accept: "application/json" } })
      if (!resp.ok) return
      const data = await resp.json()
      this.renderResults(data)
    } catch {
      // ignore transient network errors
    }
  }

  renderResults(data) {
    const sections = []

    if (data.runbooks?.length) {
      const items = data.runbooks.map((r) => `
        <a href="${r.url}" class="flex items-center justify-between rounded-lg px-3 py-2 text-xs hover:bg-zinc-800/80">
          <div class="min-w-0">
            <div class="truncate font-medium text-white">${this.escapeHtml(r.title)}</div>
            <div class="font-mono text-[11px] text-zinc-500">${this.escapeHtml(r.slug)}</div>
          </div>
          <span class="shrink-0 rounded border border-zinc-700 px-1.5 py-0.5 font-mono text-[10px] text-emerald-300">${this.escapeHtml(r.status)}</span>
        </a>
      `).join("")
      sections.push(`<div><div class="px-3 py-1 font-mono text-[10px] uppercase tracking-wider text-zinc-500">Runbooks</div>${items}</div>`)
    }

    if (data.incidents?.length) {
      const items = data.incidents.map((i) => `
        <a href="${i.url}" class="flex items-center justify-between rounded-lg px-3 py-2 text-xs hover:bg-zinc-800/80">
          <div class="min-w-0 truncate font-medium text-zinc-100">${this.escapeHtml(i.title)}</div>
          <span class="shrink-0 font-mono text-[10px] uppercase text-zinc-400">${this.escapeHtml(i.severity)} · ${this.escapeHtml(i.status)}</span>
        </a>
      `).join("")
      sections.push(`<div><div class="px-3 py-1 font-mono text-[10px] uppercase tracking-wider text-zinc-500">Incidents</div>${items}</div>`)
    }

    if (!sections.length) {
      this.resultsTarget.innerHTML = `<div class="p-6 text-center text-xs text-zinc-500">No matching incidents or runbooks.</div>`
    } else {
      this.resultsTarget.innerHTML = sections.join('<div class="my-2 border-t border-zinc-800"></div>')
    }
  }

  escapeHtml(str) {
    return String(str)
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;")
  }
}
