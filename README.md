# shva.edva.dev

Homepage for [**shva**](https://github.com/edva-lang/shva) — the structured, 3-track shell written in [Edva](https://edva.dev/).

## Hosting & DNS Setup

1. Create repository `edva-lang/shva.edva.dev` on GitHub and push `main`:
   ```bash
   git push -u origin main
   ```
2. In Cloudflare / DNS for `edva.dev`, add a CNAME record:
   ```text
   shva.edva.dev.   CNAME   edva-lang.github.io.
   ```
3. In GitHub repository **Settings → Pages**:
   - **Source**: Deploy from a branch → `main` / `/ (root)`
   - **Custom domain**: `shva.edva.dev` (pre-populated from `CNAME`)
   - Enable **Enforce HTTPS**.
