import { Controller } from "@hotwired/stimulus"

// La bienvenida v4 de Paco (onboarding/show): un paso a la vez, con "Atrás" y la barra de avance.
// Lo elegido va en campos ocultos y se manda junto al final. El idioma que aprendes cambia la
// palabra de la historia (data-learn en el elemento: el CSS muestra solo [data-learn-only] de ese
// idioma). El nivel y "tu día" son tarjetas que se deslizan: la del centro (o la de la izquierda) es
// la elegida, como en el prototipo.
export default class extends Controller {
  static targets = ["step", "back", "progress", "progressFill", "form", "learn", "learnNext", "level", "levels", "levelCard",
                    "days", "dot", "goal", "range", "goalNumber", "totalMinutes", "reviewBar", "reviewLabel", "minutesSource",
                    "appLang", "switch", "doorLabel", "advancedNote"]
  static values = { step: Number, advanced: Number }

  connect() {
    this.appLangTouched = false
    this.show(this.stepValue)
    this.setGoal()
  }

  // ── pasos ──
  next() {
    this.show(Math.min(this.stepValue + 1, this.stepTargets.length - 1))
  }

  back() {
    this.show(Math.max(this.stepValue - 1, 0))
  }

  show(index) {
    this.stepValue = index
    this.stepTargets.forEach((step, i) => (step.hidden = i !== index))
    const total = this.stepTargets.length + 1 // + la primera carta
    this.progressTarget.setAttribute("aria-valuenow", index + 1)
    this.progressFillTarget.style.width = `${Math.round(((index + 1) / total) * 100)}%`
    this.backTarget.style.visibility = index === 0 ? "hidden" : "visible"
    const name = this.stepTargets[index].dataset.step
    if (name === "level") requestAnimationFrame(() => this.centerLevel(false))
    if (name === "applang") this.prepareAppLang()
    window.scrollTo(0, 0)
  }

  // ── el idioma que aprendes ──
  pickLearn({ params: { code } }) {
    this.learnTarget.value = code
    this.element.dataset.learn = code
    this.element.querySelectorAll(".ob-option--learn").forEach((button) => {
      const on = button.dataset.code === code
      button.classList.toggle("is-on", on)
      button.setAttribute("aria-checked", on)
    })
    this.learnNextTarget.disabled = false
  }

  // ── el nivel: la tarjeta del centro ──
  pickLevel({ params: { level }, currentTarget }) {
    this.selectLevel(level)
    currentTarget.scrollIntoView({ block: "center", behavior: this.reduced ? "auto" : "smooth" })
  }

  levelScroll() {
    clearTimeout(this.levelTimer)
    this.levelTimer = setTimeout(() => {
      const box = this.levelsTarget.getBoundingClientRect()
      const middle = box.top + box.height / 2
      let best = null
      this.levelCardTargets.forEach((card) => {
        const r = card.getBoundingClientRect()
        const distance = Math.abs(r.top + r.height / 2 - middle)
        if (!best || distance < best.distance) best = { card, distance }
      })
      if (best) this.selectLevel(this.levelCardTargets.indexOf(best.card) + 1)
    }, 80)
  }

  selectLevel(level) {
    this.levelTarget.value = level
    this.levelCardTargets.forEach((card, i) => {
      card.classList.toggle("is-on", i + 1 === level)
      card.setAttribute("aria-checked", i + 1 === level)
    })
  }

  centerLevel(smooth) {
    const card = this.levelCardTargets[Number(this.levelTarget.value) - 1]
    if (card) card.scrollIntoView({ block: "center", behavior: smooth ? "smooth" : "auto" })
  }

  // ── tu día: tres tarjetas con puntitos ──
  dayScroll() {
    const cards = this.daysTarget.querySelectorAll(".ob-day")
    const width = cards[0]?.getBoundingClientRect().width || 1
    const index = Math.max(0, Math.min(cards.length - 1, Math.round(this.daysTarget.scrollLeft / (width + 12))))
    this.dotTargets.forEach((dot, i) => dot.classList.toggle("is-on", i === index))
  }

  goDay({ params: { day } }) {
    const card = this.daysTarget.querySelectorAll(".ob-day")[day]
    if (card) this.daysTarget.scrollTo({ left: card.offsetLeft - this.daysTarget.offsetLeft - 20, behavior: this.reduced ? "auto" : "smooth" })
  }

  // ── la meta diaria y los minutos ──
  setGoal() {
    if (!this.hasRangeTarget) return
    const goal = Number(this.rangeTarget.value)
    const source = this.minutesSourceTarget.dataset
    const review = Math.max(2, Math.round(goal * Number(source.perWord)))
    this.goalTarget.value = goal
    this.goalNumberTarget.textContent = goal
    this.totalMinutesTarget.textContent = Number(source.understand) + Number(source.communicate) + review
    this.reviewBarTarget.style.flex = review
    this.reviewLabelTarget.textContent = this.reviewLabelTarget.dataset.template.replace("%{n}", review)
    const min = Number(this.rangeTarget.min), max = Number(this.rangeTarget.max)
    this.rangeTarget.style.setProperty("--p", `${((goal - min) / (max - min)) * 100}%`)
  }

  // ── ¿Coco en tu idioma meta? Marcado de entrada con un nivel avanzado ──
  prepareAppLang() {
    const advanced = Number(this.levelTarget.value) >= this.advancedValue
    this.advancedNoteTarget.hidden = !advanced
    if (!this.appLangTouched) this.setAppLang(advanced)
  }

  toggleAppLang() {
    this.appLangTouched = true
    this.setAppLang(this.appLangTarget.value !== "1")
  }

  setAppLang(on) {
    this.appLangTarget.value = on ? "1" : "0"
    this.switchTarget.setAttribute("aria-checked", on)
    const code = on ? this.element.dataset.learn : document.documentElement.lang
    this.doorLabelTargets.forEach((label) => (label.textContent = label.dataset[`label${code[0].toUpperCase()}${code.slice(1)}`] || label.textContent))
  }

  get reduced() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
