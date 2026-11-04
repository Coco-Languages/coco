# Sin expire_after, la cookie de sesión no tiene fecha y el navegador la borra al cerrarse.
# En la PWA de iPhone eso pasa cada vez que iOS mata la app: te sacaba de la cuenta seguido.
# Con un año, Rails la reescribe en cada petición, así que caduca tras un año sin abrir Coco.
Rails.application.config.session_store :cookie_store, key: "_coco_session", expire_after: 1.year
