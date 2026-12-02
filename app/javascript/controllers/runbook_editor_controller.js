import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "hypothesesList", "hypothesesInput",
    "timelineList", "timelineInput",
    "stepsList", "stepsInput",
    "checksList", "checksInput"
  ]

  connect() {
    this.renderSection("hypotheses", this.parseJson(this.hypothesesInputTarget.value))
    this.renderSection("timeline", this.parseJson(this.timelineInputTarget.value))
    this.renderSection("steps", this.parseJson(this.stepsInputTarget.value))
    this.renderSection("checks", this.parseJson(this.checksInputTarget.value))
  }

  addHypothesis() {
    this.appendRow("hypotheses", { hypothesis: "", confidence: "high", reasoning: "" })
    this.syncAll()
  }

  addTimeline() {
    this.appendRow("timeline", { timestamp: "", event: "" })
    this.syncAll()
  }

  addStep() {
    this.appendRow("steps", { title: "", instruction: "" })
    this.syncAll()
  }

  addCheck() {
    this.appendRow("checks", { check: "", expected_outcome: "" })
    this.syncAll()
  }

  removeRow(event) {
    event.currentTarget.closest("[data-editor-row]")?.remove()
    this.syncAll()
  }

  moveUp(event) {
    const row = event.currentTarget.closest("[data-editor-row]")
    if (row?.previousElementSibling) {
      row.parentElement.insertBefore(row, row.previousElementSibling)
      this.syncAll()
    }
  }

  moveDown(event) {
    const row = event.currentTarget.closest("[data-editor-row]")
    if (row?.nextElementSibling) {
      row.parentElement.insertBefore(row.nextElementSibling, row)
      this.syncAll()
    }
  }

  syncAll() {
    this.hypothesesInputTarget.value = JSON.stringify(this.collectRows(this.hypothesesListTarget, ["hypothesis", "confidence", "reasoning"]))
    this.timelineInputTarget.value = JSON.stringify(this.collectRows(this.timelineListTarget, ["timestamp", "event"]))
    this.stepsInputTarget.value = JSON.stringify(this.collectRows(this.stepsListTarget, ["title", "instruction"]))
    this.checksInputTarget.value = JSON.stringify(this.collectRows(this.checksListTarget, ["check", "expected_outcome"]))
  }

  parseJson(str) {
    try {
      const parsed = JSON.parse(str || "[]")
      return Array.isArray(parsed) ? parsed : []
    } catch {
      return []
    }
  }

  renderSection(section, items) {
    const list = this[`${section}ListTarget`]
    list.innerHTML = ""
    items.forEach((item) => this.appendRow(section, item))
  }

  appendRow(section, item) {
    const list = this[`${section}ListTarget`]
    const wrapper = document.createElement("div")
    wrapper.dataset.editorRow = "true"
    wrapper.className = "rounded-lg border border-zinc-800 bg-zinc-950/70 p-3.5 space-y-2.5"

    const controls = `
      <div class="flex items-center justify-end gap-1.5 font-mono text-[11px]">
        <button type="button" data-action="runbook-editor#moveUp" class="rounded border border-zinc-800 px-1.5 py-0.5 text-zinc-400 hover:text-white cursor-pointer" title="Move up">&uarr;</button>
        <button type="button" data-action="runbook-editor#moveDown" class="rounded border border-zinc-800 px-1.5 py-0.5 text-zinc-400 hover:text-white cursor-pointer" title="Move down">&darr;</button>
        <button type="button" data-action="runbook-editor#removeRow" class="rounded border border-red-500/30 px-1.5 py-0.5 text-red-300 hover:bg-red-500/10 cursor-pointer">Remove</button>
      </div>
    `

    if (section === "hypotheses") {
      const conf = this.escapeHtml(item.confidence || "high")
      wrapper.innerHTML = `
        <div class="grid gap-2.5 sm:grid-cols-4">
          <div class="sm:col-span-3">
            <label class="block text-[11px] text-zinc-400">Hypothesis</label>
            <input type="text" data-field="hypothesis" value="${this.escapeHtml(item.hypothesis || "")}" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-white focus:border-emerald-500 focus:outline-none">
          </div>
          <div>
            <label class="block text-[11px] text-zinc-400">Confidence</label>
            <select data-field="confidence" data-action="change->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-white focus:border-emerald-500 focus:outline-none">
              <option value="high" ${conf === "high" ? "selected" : ""}>high</option>
              <option value="medium" ${conf === "medium" ? "selected" : ""}>medium</option>
              <option value="low" ${conf === "low" ? "selected" : ""}>low</option>
            </select>
          </div>
        </div>
        <div>
          <label class="block text-[11px] text-zinc-400">Reasoning</label>
          <textarea rows="2" data-field="reasoning" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-zinc-200 focus:border-emerald-500 focus:outline-none">${this.escapeHtml(item.reasoning || "")}</textarea>
        </div>
        ${controls}
      `
    } else if (section === "timeline") {
      wrapper.innerHTML = `
        <div class="grid gap-2.5 sm:grid-cols-4">
          <div>
            <label class="block text-[11px] text-zinc-400">Timestamp</label>
            <input type="text" data-field="timestamp" value="${this.escapeHtml(item.timestamp || "")}" placeholder="10:14:02Z" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 font-mono text-xs text-emerald-300 focus:border-emerald-500 focus:outline-none">
          </div>
          <div class="sm:col-span-3">
            <label class="block text-[11px] text-zinc-400">Event</label>
            <input type="text" data-field="event" value="${this.escapeHtml(item.event || "")}" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-white focus:border-emerald-500 focus:outline-none">
          </div>
        </div>
        ${controls}
      `
    } else if (section === "steps") {
      wrapper.innerHTML = `
        <div>
          <label class="block text-[11px] text-zinc-400">Step Title</label>
          <input type="text" data-field="title" value="${this.escapeHtml(item.title || "")}" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs font-medium text-white focus:border-emerald-500 focus:outline-none">
        </div>
        <div>
          <label class="block text-[11px] text-zinc-400">Instruction</label>
          <textarea rows="2" data-field="instruction" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-zinc-200 focus:border-emerald-500 focus:outline-none">${this.escapeHtml(item.instruction || "")}</textarea>
        </div>
        ${controls}
      `
    } else if (section === "checks") {
      wrapper.innerHTML = `
        <div class="grid gap-2.5 sm:grid-cols-2">
          <div>
            <label class="block text-[11px] text-zinc-400">Verification Check</label>
            <input type="text" data-field="check" value="${this.escapeHtml(item.check || "")}" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-white focus:border-emerald-500 focus:outline-none">
          </div>
          <div>
            <label class="block text-[11px] text-zinc-400">Expected Outcome</label>
            <input type="text" data-field="expected_outcome" value="${this.escapeHtml(item.expected_outcome || "")}" data-action="input->runbook-editor#syncAll" class="mt-1 w-full rounded border border-zinc-700 bg-zinc-900 px-2.5 py-1.5 text-xs text-zinc-200 focus:border-emerald-500 focus:outline-none">
          </div>
        </div>
        ${controls}
      `
    }

    list.appendChild(wrapper)
  }

  collectRows(listEl, fields) {
    return Array.from(listEl.querySelectorAll("[data-editor-row]"))
      .map((row) => {
        const obj = {}
        fields.forEach((f) => {
          const input = row.querySelector(`[data-field="${f}"]`)
          obj[f] = input ? input.value.trim() : ""
        })
        return obj
      })
      .filter((obj) => Object.values(obj).some((v) => v.length > 0))
  }

  escapeHtml(str) {
    return String(str)
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;")
  }
}
