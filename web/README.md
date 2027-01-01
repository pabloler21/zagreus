# Zagreus web

The desktop web app: film a set with the webcam or open a video, and see its reps,
score and what to correct. Experimental, and not medical advice. Not published yet.

The video never leaves the browser. MediaPipe finds the body points in a worker and
only those go to the [API](../server/README.md), which answers with the report.

## Development

Start the API first (see `server/README.md`), then:

```bash
npm install
npm run dev     # http://localhost:4321, with /api proxied to port 8000
```

Use `localhost`, not `127.0.0.1`: the API checks the address. The pose model is read
from `../models/pose_landmarker_full.task`, or from `POSE_MODEL`.

```bash
npm run check && npm test && npm run format:check
npm run build   # static files in dist/
```

`PUBLIC_API_URL` sets the API address at build time. The web and the API must share a
registrable domain (`app.example.com` and `api.example.com`), or the browser will not
send the session cookie.

## Layout

| Folder                       | What                                                   |
| ---------------------------- | ------------------------------------------------------ |
| `src/lib/`                   | Video reading, pose, camera and API client. No DOM     |
| `src/app/`                   | One script per page, plus the player and the report    |
| `src/pages/`, `src/layouts/` | Astro pages                                            |
| `src/styles/`                | Layout over the shared `design/` tokens and components |
| `src/icons/`                 | Tabler Icons, outline, MIT                             |
| `src/ranks/`                 | The nine rank emblems, drawn for Zagreus               |
