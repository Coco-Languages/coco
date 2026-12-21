// Stub de @hotwired/turbo-rails: guarda lo que se habría pintado.
export const rendered = []
export const Turbo = { renderStreamMessage: (html) => rendered.push(html) }
