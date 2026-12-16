import { Controller } from "@hotwired/stimulus"

// 🔊 Escuchar la palabra o la oración con la voz del navegador (Web Speech API): gratis, sin
// servidor. La calidad depende del aparato (buena en iPhone, Mac y Chrome de escritorio). El
// botón nace oculto y solo aparece si hay una voz para el idioma. Una oración entera suena mejor
// que una palabra sola: con contexto la voz acierta los homógrafos ("I read it yesterday").
// Espejo: speakButton en coco-extension/render.js. Opciones y por qué: coco-hq BACKLOG
// › "Escuchar la pronunciación".
//
// TODO (Michael, 2026-12-16: se lanza así en todos los idiomas, sabiendo que a veces falla): la voz
// del navegador pronuncia MAL algunas palabras, sobre todo los homógrafos del inglés ("read",
// "lead", "tear" salieron mal en el iPhone el 13/11 aun dentro de una oración), y su acento es el
// que tenga el aparato, no el de la región de la acepción. Reemplazarla por Gemini TTS desde el
// servidor, con cada audio guardado (coco-hq BACKLOG › "Pronunciación exacta"): aquí solo cambia
// play(), que pediría el audio guardado y dejaría esta voz como respaldo.
export default class extends Controller {
  static values = { text: String, lang: String }

  connect() {
    if (!("speechSynthesis" in window) || !this.langValue) return
    this.check = () => { if (this.voice() !== undefined) this.element.hidden = false }
    this.check()
    speechSynthesis.addEventListener?.("voiceschanged", this.check)
  }

  disconnect() {
    if (this.check) speechSynthesis.removeEventListener?.("voiceschanged", this.check)
  }

  // La voz del idioma: la de la región del navegador si la hay (es-MX), si no la predeterminada,
  // si no la primera. null = el navegador no lista voces (algunos iPhone): que elija él por `lang`.
  // undefined = hay voces pero ninguna de este idioma: sin botón.
  voice() {
    const voices = speechSynthesis.getVoices()
    if (!voices.length) return null
    const lang = this.langValue.toLowerCase()
    const mine = voices.filter((v) => v.lang.toLowerCase().replace("_", "-").split("-")[0] === lang)
    if (!mine.length) return undefined
    const preferred = (navigator.languages || []).map((l) => l.toLowerCase())
    return mine.find((v) => preferred.includes(v.lang.toLowerCase().replace("_", "-"))) ||
      mine.find((v) => v.default) || mine[0]
  }

  play(event) {
    event.preventDefault()
    event.stopPropagation()
    speechSynthesis.cancel()
    const utterance = new SpeechSynthesisUtterance(this.textValue)
    utterance.lang = this.langValue
    const voice = this.voice()
    if (voice) utterance.voice = voice
    utterance.rate = 0.9
    speechSynthesis.speak(utterance)
  }
}
