import { Controller } from "@hotwired/stimulus"

// Pistas al estudiar (CardHints): una por toque. Cada pista trae en data-qualities las notas que
// quedan después de verla; los otros botones se apagan (el servidor topa la nota igual) y el
// número de pistas viaja con la nota (hints_used).
export default class extends Controller {
  static targets = ["item", "button", "label", "notice", "noticeText"]
  static values = { more: String }

  next() {
    const item = this.itemTargets.find(el => el.hidden)
    if (!item) return

    item.hidden = false
    const used = this.itemTargets.filter(el => !el.hidden).length
    this.element.querySelectorAll("input[name=hints_used]").forEach(input => { input.value = used })

    const allowed = item.dataset.qualities.split(" ")
    this.element.querySelectorAll("button[data-quality]").forEach(button => {
      button.disabled = !allowed.includes(button.dataset.quality)
    })
    this.noticeTextTarget.textContent = item.dataset.notice
    this.noticeTarget.hidden = false

    this.labelTarget.textContent = this.moreValue
    if (used === this.itemTargets.length) this.buttonTarget.disabled = true
  }
}
