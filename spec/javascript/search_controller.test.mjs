// search_controller.js: cancelar una búsqueda en curso (revisión de Michael a coco#89).
// Corre con `node --test spec/javascript` (spec/javascript_spec.rb lo llama desde rspec).
import { test, beforeEach } from "node:test"
import assert from "node:assert/strict"
import { register } from "node:module"

register("./stubs/loader.mjs", import.meta.url)
const { rendered } = await import("./stubs/turbo.mjs")
const { default: SearchController, abandon } = await import("../../app/javascript/controllers/search_controller.js")

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const stream = (word) => `<turbo-stream action="update" target="search-page"><template>${word}</template></turbo-stream>` +
  `<turbo-stream action="visit" target="/terminos/${word}"></turbo-stream>`

// Un servidor falso: cada búsqueda responde tras `delay` ms, y respeta el abort como el fetch de verdad.
let requests
function fakeFetch(delays) {
  return (url, { signal, body }) => {
    const n = requests.push(url)
    const delay = delays[n - 1] ?? 0
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const bytes = new TextEncoder().encode(stream(`busqueda${n}`))
        resolve(new Response(new ReadableStream({ start(c) { c.enqueue(bytes); c.close() } })))
      }, delay)
      signal?.addEventListener("abort", () => {
        clearTimeout(timer)
        reject(new DOMException("aborted", "AbortError"))
      })
    })
  }
}

function controller() {
  const button = { value: "Buscar", classList: { add() {}, remove() {} }, setAttribute() {}, removeAttribute() {} }
  const element = {
    posted: 0,
    notices: [],
    querySelector: (sel) => (sel === "[type=submit]" ? button : null),
    origin: [],
    querySelectorAll() { return this.origin },
    append() {},
    submit() { this.posted++ }
  }
  const c = new SearchController(element)
  c.streamUrlValue = "/buscar/vivo"
  c.wordTarget = { value: "llevar" }
  c.inProgressValue = "en curso"
  c.submittingValue = "Buscando…"
  c.notice = (text) => element.notices.push(text)
  return c
}
const submitEvent = () => ({ preventDefault() {} })

beforeEach(() => {
  rendered.length = 0
  requests = []
  globalThis.window = { ReadableStream }
  globalThis.FormData = class {}
  globalThis.document = { querySelectorAll: () => [], querySelector: () => null, getElementById: () => ({ replaceChildren() {} }) }
})

test("cancelar antes de la cabeza: no pinta nada de esa búsqueda, no cae al POST y se puede buscar enseguida", async () => {
  globalThis.fetch = fakeFetch([80, 0]) // la primera tarda, la segunda no
  const c = controller()
  const first = c.submit(submitEvent())
  await sleep(10)
  c.cancel() // Cancelar en el inicio, antes de que llegue la cabeza
  const second = c.submit(submitEvent()) // otra búsqueda enseguida
  await Promise.all([first, second])
  await sleep(100) // por si la primera respondiera tarde

  assert.equal(requests.length, 2, "una petición por búsqueda, sin repetir")
  assert.equal(c.element.posted, 0, "una búsqueda cancelada no cae al POST de siempre")
  assert.deepEqual(c.element.notices, [], "la segunda no se toma como repetida")
  assert.ok(rendered.length > 0 && rendered.every((html) => html.includes("busqueda2")), "solo se pinta la segunda")
})

test("Enter otra vez mientras espera: avisa y no pide de nuevo", async () => {
  globalThis.fetch = fakeFetch([30])
  const c = controller()
  const first = c.submit(submitEvent())
  await c.submit(submitEvent())
  await first
  assert.equal(requests.length, 1)
  assert.deepEqual(c.element.notices, ["en curso"])
})

test("cancelar sin búsqueda en curso no hace nada", () => {
  const c = controller()
  assert.doesNotThrow(() => c.cancel())
})

// "atrás" (o irse a otra página) mientras la búsqueda espera: el visit tardío no te jala de vuelta
// (revisión de Michael a coco#90), y se puede buscar enseguida.
test("irse antes de la respuesta: no pinta nada tarde y deja buscar otra vez", async () => {
  globalThis.fetch = fakeFetch([60, 0])
  const c = controller()
  const first = c.submit(submitEvent())
  await sleep(10)
  abandon() // popstate o turbo:visit de otra página
  const second = c.submit(submitEvent())
  await Promise.all([first, second])
  await sleep(80)
  assert.equal(requests.length, 2)
  assert.deepEqual(c.element.notices, [], "la segunda no se toma como repetida")
  assert.ok(rendered.every((html) => html.includes("busqueda2")), "lo de la primera nunca se pinta")
})

test("cancelar suelta el texto de origen: la búsqueda siguiente no queda atribuida a la canción", () => {
  const c = controller()
  const removed = []
  c.element.origin = ["contenido", "frase", "reemplazar"].map((name) => ({ name, remove() { removed.push(name) } }))
  c.hasContextTarget = true
  c.contextTarget = { value: "Me llevé tu corazón." }
  c.cancel() // sin búsqueda en curso: igual suelta el origen
  assert.deepEqual(removed, ["contenido", "frase", "reemplazar"])
  assert.equal(c.contextTarget.value, "")

  c.element.origin = [] // sin origen, no toca la oración que escribiste tú
  c.contextTarget.value = "Mi oración."
  c.cancel()
  assert.equal(c.contextTarget.value, "Mi oración.")
})

test("una búsqueda que falla no se mide con la respuesta del reintento", async () => {
  const replies = [
    `<turbo-stream action="update" target="search-answer"><template>falló</template></turbo-stream>`,
    `<turbo-stream action="visit" url="/terminos/1?buscado=llevar&amp;respuesta=22"></turbo-stream>`
  ]
  const timings = []
  globalThis.fetch = async (url, { body }) => {
    if (url === "/buscar/tiempo") return timings.push(body)
    return new Response(replies.shift())
  }
  let onTermPage = false
  globalThis.document.querySelectorAll = (sel) => (onTermPage && sel === ".aidict-actions" ? [{ offsetParent: {} }] : [])
  globalThis.document.querySelector = () => ({ content: "token" })
  globalThis.location = { href: "https://coco.test/terminos/1?buscado=llevar&respuesta=22" }
  globalThis.requestAnimationFrame = (look) => setTimeout(look, 5)

  const c = controller()
  await c.submit(submitEvent()) // falla dentro del stream: se avisa, sin "visit"
  await sleep(150)
  await c.submit(submitEvent()) // el reintento sí llega a su página
  onTermPage = true
  await sleep(30)
  delete globalThis.requestAnimationFrame
  delete globalThis.location

  assert.equal(timings.length, 1, "solo se mide el reintento")
  assert.equal(timings[0].get("respuesta"), "22")
  assert.ok(Number(timings[0].get("completa")) < 0.1, "desde que se envió el reintento, no la que falló")
})
