import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// El formulario de búsqueda: cambia los placeholders con la pestaña, y con ?go=1 (el Atajo de
// iOS) busca solo al cargar.
//
// Búsqueda en dos tiempos: en vez del POST de siempre, pide /buscar/vivo y va pintando los
// <turbo-stream> a medida que llegan (primero el gloss, luego un "visit" a la página con el matiz).
// Turbo lee las respuestas de formulario enteras, por eso el fetch es a mano. Si algo falla antes
// de empezar, cae al POST normal.
//
// Cancelar (revisión de Michael a coco#89): la búsqueda en curso vive aquí, fuera de la instancia,
// porque la cabeza reemplaza el formulario y su controlador. "search:cancel" la aborta: lo que
// llegue tarde ya no se pinta (ni la cabeza ni el "visit"), no cae al POST de siempre, y se puede
// buscar otra vez enseguida.
//
// Irse a otra página mientras llega (revisión de Michael a coco#90: "atrás" desde una búsqueda que
// arrancó en Consumir) también la aborta: el "visit" tardío no te jala de vuelta. Solo el "visit" de
// la propia búsqueda (search.leaving) no cuenta como irse.
let current = null

export function abandon() {
  if (!current || current.leaving) return
  current.controller.abort()
  current = null
}
globalThis.addEventListener?.("popstate", abandon)
globalThis.document?.addEventListener("turbo:visit", abandon)

// Cuánto tarda en verse algo útil (el gloss, la frase de tu oración o la primera opción) y la respuesta
// entera, desde que se envía la búsqueda. Se mira en cada cuadro, así cuenta lo que se ve y no lo que
// llegó; lo de la búsqueda anterior no cuenta porque está oculto (data-search-stale). Con la pestaña
// en segundo plano no hay cuadros: esa medida se descarta. Solo cuenta la página de la respuesta de esta
// búsqueda (search.answer): una que falló no se mide con la del reintento. Se guarda en ai_responses.meta.
const USEFUL = ".aidict-gloss, .aidict-here, .aidict-option"

function measure(search) {
  const { signal } = search.controller
  if (typeof requestAnimationFrame !== "function") return
  const start = performance.now()
  const elapsed = () => ((performance.now() - start) / 1000).toFixed(2)
  const visible = (selector) => [...document.querySelectorAll(selector)].some((el) => el.offsetParent)
  let first = null
  const look = () => {
    if (signal.aborted || document.hidden || elapsed() > 60) return
    if (!first && visible(USEFUL)) first = elapsed()
    if (!visible(".aidict-actions")) return requestAnimationFrame(look) // solo está en la página del término

    const id = new URL(location.href).searchParams.get("respuesta")
    const token = document.querySelector("meta[name=csrf-token]")?.content
    if (!id || id !== search.answer || !token) return
    const body = new URLSearchParams({ respuesta: id, primera: first ?? "", completa: elapsed() })
    fetch("/buscar/tiempo", { method: "POST", body, keepalive: true, headers: { "X-CSRF-Token": token } }).catch(() => {})
  }
  requestAnimationFrame(look)
}

export default class extends Controller {
  static targets = ["tab", "word", "context", "contextLabel", "contextHelp"]
  static values = { go: Boolean, streamUrl: String, submitting: String, inProgress: String }

  connect() {
    if (!this.goValue || document.documentElement.hasAttribute("data-turbo-preview")) return
    // Una sola vez: al volver con "atrás" (desde Leer, por ejemplo) no se busca de nuevo. Se apaga en
    // la página (la foto que guarda Turbo) y se quita ?go=1 de la URL.
    this.goValue = false
    const url = new URL(window.location.href)
    url.searchParams.delete("go")
    history.replaceState(history.state, "", url)
    // la página del término reemplaza este paso en el historial: un solo "atrás" vuelve al texto
    const replace = document.createElement("input")
    Object.assign(replace, { type: "hidden", name: "reemplazar", value: "1" })
    this.element.append(replace)
    this.element.requestSubmit()
  }

  // En el inicio (searches/_home_form) la pestaña también cambia la etiqueta y la ayuda del contexto.
  pick(event) {
    const radio = event.currentTarget
    this.tabTargets.forEach((tab) => {
      tab.classList.toggle("aidict-tab--active", tab.contains(radio))
      tab.setAttribute("aria-checked", tab.contains(radio))
    })
    this.wordTarget.placeholder = radio.dataset.word
    this.contextTarget.placeholder = radio.dataset.context
    if (radio.dataset.wordLabel) this.wordTarget.setAttribute("aria-label", radio.dataset.wordLabel)
    if (this.hasContextLabelTarget) this.contextLabelTarget.textContent = radio.dataset.contextLabel
    if (this.hasContextHelpTarget) this.contextHelpTarget.textContent = radio.dataset.contextHelp
  }

  async submit(event) {
    // Enter otra vez mientras la búsqueda espera a la IA (Paco, 24/11): no se repite, se avisa.
    // El botón no se deshabilita (aria-disabled) porque deshabilitado el Enter no avisaría nada.
    if (current) {
      event.preventDefault()
      return this.notice(this.inProgressValue)
    }
    if (!this.streamUrlValue || !window.ReadableStream || !this.wordTarget.value.trim()) return
    event.preventDefault()

    const button = this.element.querySelector("[type=submit]")
    const label = button.value
    const search = (current = { controller: new AbortController(), button, label })
    button.setAttribute("aria-disabled", "true")
    button.classList.add("aidict-btn-search--waiting")
    button.value = this.submittingValue
    button.classList.add("aidict-btn-search--busy") // late hasta que llega la cabeza
    document.querySelectorAll("[data-search-stale]").forEach((el) => (el.hidden = true))
    document.getElementById("search-answer").replaceChildren()

    measure(search)
    let started = false
    try {
      const response = await fetch(this.streamUrlValue, {
        method: "POST",
        signal: search.controller.signal,
        body: new FormData(this.element),
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
        }
      })
      if (!response.ok || !response.body) throw new Error(`HTTP ${response.status}`)

      const reader = response.body.getReader()
      const decoder = new TextDecoder()
      let buffer = ""
      for (;;) {
        const { done, value } = await reader.read()
        if (done || search.controller.signal.aborted) break
        buffer += decoder.decode(value, { stream: true })
        let end
        while (!search.controller.signal.aborted && (end = buffer.indexOf("</turbo-stream>")) !== -1) {
          const cut = end + "</turbo-stream>".length
          const chunk = buffer.slice(0, cut)
          if (chunk.includes('action="visit"')) {
            search.leaving = true // la búsqueda misma se va a su página
            search.answer = chunk.match(/respuesta=(\d+)/)?.[1]
          }
          Turbo.renderStreamMessage(chunk)
          buffer = buffer.slice(cut)
          started = true
          button.classList.remove("aidict-btn-search--busy") // ahora late "Llega el matiz…"
        }
      }
    } catch (error) {
      // cancelada a propósito: nada que avisar ni que reintentar
      if (search.controller.signal.aborted) return
      console.error("search stream", error)
      // sin nada pintado, el POST de siempre (form.submit() no vuelve a pasar por aquí)
      if (!started) return this.element.submit()
    }
    if (current === search) this.finish(search)
  }

  // "search:cancel" (Cancelar en el inicio): corta la búsqueda en curso y deja buscar otra
  cancel() {
    this.forgetOrigin()
    if (!current) return
    const search = current
    search.controller.abort()
    this.finish(search)
  }

  // Cancelar también suelta el texto de donde salió la búsqueda (revisión de Michael a coco#90): sin
  // esto, buscar otra cosa después llevaba el contenido, la frase y el "reemplazar" de la canción (y su
  // oración), y la búsqueda nueva quedaba atribuida a ella. También se quitan de la URL.
  forgetOrigin() {
    const origin = this.element.querySelectorAll("input[name=contenido], input[name=frase], input[name=reemplazar]")
    if (!origin.length) return
    origin.forEach((input) => input.remove())
    if (this.hasContextTarget) this.contextTarget.value = ""
    if (!globalThis.location) return
    const url = new URL(globalThis.location.href)
    for (const key of ["word", "context", "contenido", "frase", "go"]) url.searchParams.delete(key)
    history.replaceState(history.state, "", url)
  }

  finish(search) {
    if (current === search) current = null
    const { button, label } = search
    button.classList.remove("aidict-btn-search--busy", "aidict-btn-search--waiting")
    button.removeAttribute("aria-disabled")
    button.value = label
  }

  notice(text) {
    let note = this.element.querySelector(".aidict-search-notice")
    if (!note) {
      note = document.createElement("div")
      note.className = "aidict-notice aidict-search-notice"
      note.setAttribute("role", "status")
      this.element.append(note)
    }
    note.textContent = text
    clearTimeout(this.noticeTimer)
    this.noticeTimer = setTimeout(() => note.remove(), 3000)
  }
}
