import { Controller } from "@hotwired/stimulus"

// Las fotos del inicio (Paco, Main.dc.html): se turnan con un fundido de 1.2 s cada 30 s. Se quedan
// quietas mientras buscas (.home--searching), con la pestaña oculta y con "reducir movimiento".
export default class extends Controller {
  static targets = ["photo"]
  static values = { seconds: { type: Number, default: 30 } }

  connect() {
    this.index = 0
    this.motion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.timer = setInterval(() => this.next(), Math.max(3, this.secondsValue) * 1000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  next() {
    if (this.photoTargets.length < 2 || this.motion.matches || document.hidden) return
    if (this.element.classList.contains("home--searching")) return
    const current = this.photoTargets[this.index]
    this.index = (this.index + 1) % this.photoTargets.length
    const next = this.photoTargets[this.index]
    current.classList.replace("is-shown", "is-leaving")
    next.classList.add("is-shown")
    setTimeout(() => current.classList.remove("is-leaving"), 1300)
  }
}
