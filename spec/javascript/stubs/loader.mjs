// Manda los imports de importmap a los stubs (node no conoce el importmap de Rails).
const stubs = {
  "@hotwired/stimulus": new URL("./stimulus.mjs", import.meta.url).href,
  "@hotwired/turbo-rails": new URL("./turbo.mjs", import.meta.url).href
}
export async function resolve(specifier, context, next) {
  if (stubs[specifier]) return { url: stubs[specifier], shortCircuit: true }
  return next(specifier, context)
}
