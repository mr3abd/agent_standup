import { Controller } from "@hotwired/stimulus"

// Reloads a turbo-frame every few seconds until told to stop.
// Used on the "Connect an agent" page to turn green when the first sync arrives.
export default class extends Controller {
  static values = { url: String, interval: { type: Number, default: 4000 }, done: Boolean }

  connect() {
    if (this.doneValue) return
    const frame = this.element.closest("turbo-frame")
    this.timer = setInterval(() => (frame.src ? frame.reload() : (frame.src = this.urlValue)), this.intervalValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }
}
