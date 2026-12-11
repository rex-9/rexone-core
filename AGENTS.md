# Autonomous AI Agent & Development Guidelines (`rexone-core`)

## 🏛️ Immutable Project Laws & Constitutional Guidelines

1. **Supreme Primacy of the Law (`LAW.md`)**:
   - `LAW.md` is the non-negotiable constitutional framework and takes **ABSOLUTE FIRST PRIORITY** over existing code, implementation conveniences, or external assumptions.
   - **NEVER modify, bend, or "fix" `LAW.md` to accommodate non-compliant code.**
   - If existing code violates or deviates from `LAW.md`, **THE CODE IS WRONG - FIX THE CODE.**
   - `LAW.md` may ONLY be adjusted when the project creator (Rex) explicitly decrees a constitutional law change.

2. **Omnipresent Documentation Synchronization (`docs/SCHEMA.md`, `README.md`, `ECOSYSTEM.md`)**:
   - **`docs/SCHEMA.md`**: MUST be updated synchronously EVERY TIME the database schema or `ApplicationRecord` models are created, migrated, altered, or updated (strictly core business tables; never background telemetry).
   - **`README.md`**: MUST be updated synchronously whenever features, routes, endpoints, background queues/jobs, CLI scripts, or configuration parameters are added, modified, or retired.
   - **`ECOSYSTEM.md`**: MUST be updated synchronously whenever changes affect cross-platform contracts, WebSocket event catalogs, shared data structures, or communication protocols between Core, Web, and Mobile.
   - **Same Turn Synchronization**: Documentation is NOT an afterthought; update documentation files in the exact same turn as code changes.

3. **Storage Provider Standard**:
   - Default `STORAGE_PROVIDER` is `garage` (self-hosted S3-compatible storage on port 3100).
   - Universal storage key identifier is `storage_key`. Never use provider-specific terms like `public_id` in domain tables or controllers.

4. **Strict Git Safety Protocol**:
   - NEVER propose, execute, or ask about `git add`, `git commit`, or `git push`.

5. **Environment File & Secret Isolation Protocol**:
   - NEVER read, view, parse, or directly modify local gitignored `.env` files.
   - Only `.env.example` (and other `*.example` files) may be maintained for schema definitions (adding new configuration keys).
   - Committed `*.example` files (`.env.example`, `google-services.json.example`, `GoogleService-Info.plist.example`, `database.example.yml`) MUST strictly contain generic dummy placeholders (`example.com`, `YOUR_PROJECT_ID`, `YOUR_PROJECT_NUMBER`, `YOUR_API_KEY`, `changeme_...`). They must NEVER contain real brand domain names, private infrastructure IDs, live Firebase project names/buckets, package identifiers, or secrets.
   - Rebranding scripts and automation MUST NEVER touch or mutate `*.example` files.
   - Always provide explicit, clean copy-paste snippets for developers to apply to their local gitignored files manually.
   - Do NOT run out-of-band scripts or commands that mutate local state without leaving traces in git source control.

6. **Zero Loose Code & Clean Parameter Contracts (Law U12)**:
   - Method signatures, service gateways, controller actions, and API payloads MUST define unambiguous, deterministic parameter contracts.
   - NEVER define loose optional parameters, fallback aliases, or duplicate synonym keys (e.g. `user_name: nil, name: nil`).
   - Pass cohesive domain entities directly (e.g. `Center.welcome(user)`) when already in memory; never force callers to unpack primitive attributes.
   - "No legacy, no backward compatibility, complete wipe out and replacement." Zero dead code, zombie branches, or obsolete shims.

7. **Human-Readable Code, Plain English & Zero Alien Syntax (Law U13)**:
   - Code is written for humans to read, understand, review, and audit with zero mental friction.
   - Use compact, straightforward, natural English words for variables and methods. No cryptic abbreviations or acronym soup.
   - Avoid alien syntax, dense one-liners, nested ternaries, or esoteric metaprogramming. Prefer clean, idiomatic control flow.

8. **Tailwind CSS v4 Canonical Class Standard (Web)**:
   - Always write canonical Tailwind CSS v4 utility classes (`tailwindcss/canonical-classes` is strictly enforced in ESLint and `npm run check:architecture`):
     - **Important modifier**: Use trailing `!` (`h-9! w-9! px-8!`), NEVER leading `!` (`!h-9 !w-9 !px-8`).
     - **Opacity modifier**: Use shorthand percentage scale (`bg-white/4`, `hover:bg-white/8`), NEVER arbitrary decimal opacity (`bg-white/[0.04]`, `hover:bg-white/[0.08]`).
     - **Spacing scale (`1` = `4px` / `0.25rem`)**: Use native numeric spacing scale (`min-w-45`, `w-100`, `max-h-75`), NEVER arbitrary pixel equivalents (`min-w-[180px]`, `w-[400px]`, `max-h-[300px]`).
     - **Tailwind v4 utility names**: Use `shrink-0` (not `flex-shrink-0`), `grow` (not `flex-grow`), and `bg-linear-to-*` (not `bg-gradient-to-*`).

9. **Anti-AI-Writing Standard & Zero Em-Dashes (`Wikipedia:Signs_of_AI_writing`)**:
   - Reference standard: `https://en.wikipedia.org/wiki/Wikipedia:Signs_of_AI_writing`. Avoid AND actively clean all AI writing tells whenever writing or editing code, comments, UI copy, locales, AI prompts, tests, or documentation (do not modify auto-generated schema or migration files for this).
   - **Zero Em-Dashes**: NEVER use the Unicode em-dash character (U+2014). Use standard keyboard punctuation instead: a regular hyphen (`-` or ` - `), comma, colon, or parentheses.
   - **No Inflated Significance or Puffery**: Avoid promotional filler such as "pivotal moment", "testament to", "enduring legacy", "shaping the future", or exaggerated claims.
   - **No Cliché AI Vocabulary**: Avoid overused AI words including `delve`, `tapestry`, `vibrant`, `seamless`, `elevate`, `foster`, `beacon`, `realm`, `crucial`, `underscore`, `showcase`, `landscape`, `game-changer`, and `intricate`.
   - **No Structural Tells**: Avoid rule-of-three synonym padding, negative parallelisms ("not just X, it's Y" / "not only X, but also Y"), superficial `-ing` participial tack-ons ("...highlighting its importance"), sycophantic filler ("Great question!", "Certainly!"), and hollow wrap-up conclusions ("In summary, this demonstrates...").
   - Write direct, factual, plain English that reads like a skilled human engineer or executive wrote it.

10. **Confidentiality & Zero Technical Exposure in Public SEO/GEO Docs**:
   - Public-facing files and outputs (`public/robots.txt`, `public/sitemap.xml`, `public/llms.txt`, `public/llms-full.txt`, dynamic SSR HTML/JSON-LD, meta tags, and public marketing copy) MUST NEVER expose confidential technical architecture, tech stack, frameworks, databases, storage engines, internal API or WebSocket routes (`/v1/*`, `/cable`), admin routes (`/admin/*`), repository names, internal schema/column names, or any reverse-engineerable or attack-surface details.
   - Public SEO/GEO artifacts must describe only the human-facing product vision, user experience, and public discovery URLs.
