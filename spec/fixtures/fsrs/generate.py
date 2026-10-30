# Genera py_fsrs_histories.json, la referencia de spec/lib/fsrs_spec.rb.
#   python3 -m venv /tmp/v && /tmp/v/bin/pip install fsrs==6.3.2
#   /tmp/v/bin/python spec/fixtures/fsrs/generate.py > spec/fixtures/fsrs/py_fsrs_histories.json
# Historias al azar (semilla fija) con repasos a tiempo, tarde y temprano. Todos a la misma
# hora del día, así los "días" de 24 h de py-fsrs coinciden con los días de calendario de Coco.
import json, random
from datetime import datetime, timedelta, timezone
from fsrs import Scheduler, Card, Rating

random.seed(7)
scheduler = Scheduler(enable_fuzzing=False)
histories = []
for _ in range(40):
    card, t, reviews = Card(), datetime(2026, 1, 1, 12, tzinfo=timezone.utc), []
    for _ in range(12):
        rating = random.choice([1, 2, 3, 3, 3, 4])
        card, _ = scheduler.review_card(card, Rating(rating), t)
        reviews.append({"at": t.isoformat(), "rating": rating, "state": card.state.name.lower(), "step": card.step,
                        "stability": round(card.stability, 6), "difficulty": round(card.difficulty, 6),
                        "due": card.due.isoformat()})
        gap = card.due - t
        days = max(gap.days + random.choice([0, 0, 0, 1, 3, 10, -1]), 0) if gap >= timedelta(days=1) else 0
        t = t + (timedelta(days=days) if days else gap)
    histories.append(reviews)
print(json.dumps(histories, separators=(",", ":")))
