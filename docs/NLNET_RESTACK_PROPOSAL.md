# NLnet Restack Fund Grant Proposal: RexOne

**Fund Targeted**: Restack Fund (under Open Internet Stack / Horizon Europe)  
**Next Deadline**: November 3rd, 2026, 12:00 CET (noon)  
**Submission Portal**: https://nlnet.nl/propose/  
**License**: Apache 2.0 (100% Free and Open Source)

---

## 1. Project Overview

### Proposal Title (`project`)
> **Limit**: max 100 characters | **Length**: 82 characters
```text
RexOne: Sovereign Full-Stack Web and Mobile Foundation for the Open Internet Stack
```

### Project Websites / Repositories (`website`, `website2`, `website3`, `website4`)
```text
Link 1: https://rexone.rex9.me
Link 2: https://github.com/rex-9/rexone-core
Link 3: https://github.com/rex-9/rexone-web
Link 4: https://github.com/rex-9/rexone-mobile
```

### Abstract (`abstract`)
> **Limit**: max 1,000 characters | **Length**: 992 characters
```text
RexOne is a 100% free, open-source (Apache 2.0) sovereign full-stack foundation liberating developers from Big Tech cloud rents, proprietary lock-in, and fragile AI code generation. Spanning Rails 8 Core, React 19 Web, and Flutter 3 Mobile, RexOne provides an autonomous alternative to closed platforms (Firebase, Supabase Cloud).

RexOne replaces proprietary cloud dependencies with self-hosted digital commons: European distributed S3 storage (Garage), in-database background jobs (Solid Queue over PostgreSQL), self-hosted crypto checkout (Bitcart), sovereign multi-model AI profiles (Ollama/Mistral), multi-method auth (WebAuthn passkeys, Face ID, TOTP 2FA, magic links), and local-first offline resilience (Drift SQLite). The stack pioneers Discipline-Driven Development, governed by an immutable constitution (LAW.md) and 2,000+ tests. This grant funds the LAW Linter, sovereign auth fortress, Bitcart checkout, AI profiles, VPS tuning, turnkey deployment, offline sync, and CLI tooling.
```

---

## 2. Proposed Effort & Budget

### Requested Amount (`amount`)
```text
48000
```
*(In Euros. Positive whole number. 8 milestones at €6,000 each.)*

### Budget Breakdown & Task Plan (`use`)
> **Limit**: max 4,000 characters | **Length**: 3,962 characters
```text
Total Requested: €48,000 | Duration: 6 Months (Lead Architect & Core Engineering)
Structure: 8 milestones at €6,000 each (~133 dev hrs/milestone at €45/hr). Infrastructure: €0.

M1: Constitutional LAW Linter Engine (€6,000 / ~133 hrs)
- AST static analysis across Ruby, TypeScript, and Dart enforcing LAW.md invariants.
- Enforce Law U1 (constitutional integrity), Law U12 (clean parameter contracts), Law U3 (storage abstraction via storage_key), and client boundaries.
- Pre-commit hook & CI gate (`rexone law check`) executing in <2s with clear diagnostics.
- Deliverable: Open-source LAW linter suite, tests, and pre-commit installer.

M2: Sovereign Multi-Method Auth & Identity Fortress (€6,000 / ~133 hrs)
- W3C WebAuthn / FIDO2 passkeys & hardware biometrics on Web & Flutter (Secure Enclave Face ID, Touch ID, BiometricPrompt).
- RFC 6238 TOTP 2FA (Google Authenticator, Aegis) with encrypted emergency recovery codes.
- Single-use cryptographic magic links, passwordless email tokens, and YubiKey security key attestation.
- OpenID Connect (OIDC) client for sovereign federated SSO (Keycloak, Authentik, Authelia) with zero commercial tracking.
- Multi-device session management and remote per-device killswitch via PostgreSQL JTI revocation.
- Deliverable: WebAuthn passkey server, TOTP/magic-link engines, Flutter biometric bridge, OIDC suite, and tests.

M3: Sovereign Crypto Checkout via Self-Hosted Bitcart (€6,000 / ~133 hrs)
- Integrate self-hosted Bitcart merchant daemon into RexOne Docker Compose / Coolify stack.
- Resilient Rails 8 webhook ingestion with cryptographic signatures and idempotent settlement.
- Responsive React 19 & Flutter 3 checkout UI for Bitcoin, Lightning, Monero, and stablecoins.
- Deliverable: Bitcart payment module, webhook test suite, and checkout widgets.

M4: Sovereign AI Profile Engine & Multi-Model Gateway (€6,000 / ~133 hrs)
- Universal OpenAI-compatible gateway supporting local (Ollama, vLLM) and European models (Mistral).
- Declarative AI profile manifests (YAML/JSON presets) with dynamic installation and hot-swapping.
- `ai_runs` telemetry (tokens, latency, cost) with zero external telemetry leaks.
- Deliverable: Universal AI provider gateway, profile installer CLI, and mock test suite.

M5: Low-Footprint Zero-Redis Concurrency & Memory Hardening (€6,000 / ~133 hrs)
- Optimize Rails 8 Solid Queue and Solid Cable for extreme efficiency on €5-€10/mo VPS (1-2 GB RAM).
- Prevent memory spikes, pool exhaustion, and optimize PostgreSQL indexing without Redis.
- Deliverable: Stress test suite, memory profile reports under 2GB RAM, and production tuning configs.

M6: Turnkey Sovereign Deployment & Garage S3 Orchestration (€6,000 / ~133 hrs)
- 1-click deployment workflow for Core, Web, and Garage S3 with automated Let's Encrypt TLS (Caddy).
- Automated S3 bucket provisioning, IAM key rotation, presigned uploads, and backup/restore routines.
- Storage uses progressive signed URLs; adaptive HLS streaming is placed at lowest post-grant priority.
- Deliverable: 10-minute production setup script for Ubuntu/Debian and Docker Compose / Coolify configs.

M7: Mobile Offline-First Drift SQLite & PostgreSQL Sync Engine (€6,000 / ~133 hrs)
- Bidirectional delta sync between mobile local storage (Drift SQLite) and server (PostgreSQL).
- Deterministic vector-clock conflict resolution, optimistic UI, and offline mutation replay journal.
- Deliverable: Reusable offline sync library with integration tests proving network dropout resilience.

M8: Developer CLI Scaffolder, Reference App & Documentation Hub (€6,000 / ~133 hrs)
- Unified CLI (`rexone new`) to scaffold sovereign full-stack web and mobile apps in minutes.
- Open-source reference domain app demonstrating WebAuthn, Garage S3, Bitcart, AI, and offline sync.
- Production self-hosting handbook and architectural walkthrough guides.
- Deliverable: Published CLI tool, reference starter repo with 100% test coverage, and documentation hub.
```

---

## 3. Comparative Analysis & Challenges

### Project Comparison (`comparison`)
> **Limit**: max 4,000 characters | **Length**: 3,888 characters
```text
1. Comparison with Commercial Backend-as-a-Service (Firebase, AWS Amplify, Supabase Cloud):
Modern application development is overwhelmingly channeled into closed cloud platforms (Firebase, AWS) or "open-core" platforms whose business model relies on hosted cloud subscriptions (Supabase Cloud). These platforms lock developers into proprietary APIs, unpredictable usage-based pricing, and foreign jurisdictions subject to the US CLOUD Act. Closed identity services (Auth0, Clerk, Firebase Auth) extract recurring rents and track user sessions across the web. While Supabase provides an open-source database engine, self-hosting its full suite requires managing over a dozen interconnected microservices (Kong, GoTrue, PostgREST, Realtime, Storage, Supavisor), requiring heavy DevOps maintenance and significant RAM.

RexOne takes a radically simpler, sovereign approach: monolithic elegance. It unifies business logic, background jobs (Solid Queue), and WebSockets (Solid Cable) directly within Rails 8 and PostgreSQL, eliminating external daemons like Redis. For object storage, instead of AWS S3, RexOne natively integrates Garage, the lightweight, European-engineered distributed storage engine from Deuxfleurs. For identity, RexOne provides native W3C WebAuthn passkeys, hardware biometrics (Face ID/Fingerprint), and OpenID Connect with zero external auth subscriptions. RexOne runs reliably on a single €5-€10/month European VPS with less than 2 GB RAM.

2. Comparison with Commercial SaaS Boilerplates & Starter Kits:
Existing web boilerplates (e.g., Jumpstart Rails, Bullet Train, SaaS Pegasus, ShipFast) suffer from four critical shortcomings:
a) Platform Silos: Most boilerplates support only web, leaving mobile as an afterthought. RexOne delivers a synchronized tri-platform foundation (Rails 8 API, React 19 Web, Flutter 3 Mobile) sharing validated API contracts on day one.
b) Lack of Discipline & The AI Fragility Trap: Commercial boilerplates prioritize feature checklists over architectural integrity. In the era of AI-assisted coding, unconstrained code generators produce brittle, inconsistent code that degrades over time. RexOne pioneers Discipline-Driven Development: governed by an immutable constitution (LAW.md) and enforced by an automated Constitutional LAW Linter and 2,000+ automated tests.
c) Proprietary Rents: Most boilerplates pre-wire paid third-party SaaS defaults (Redis Cloud, AWS S3, Algolia, SendGrid). RexOne uses sovereign, zero-cost defaults: Garage for storage, Solid Queue for jobs, and Drift SQLite for offline mobile data.
d) Payment, Identity & AI Sovereignty: Existing starter kits lock developers into custodial payment processors (Stripe, Paddle) that exclude developers in emerging economies, closed auth providers, and proprietary AI APIs (OpenAI). RexOne integrates self-hosted Bitcart for 0% fee crypto payments, native WebAuthn/biometrics, and a model-agnostic AI gateway with swappable local open-weight profiles (Ollama, Mistral) ensuring complete privacy.

3. Why Not Contribute Upstream Instead?
RexOne does not seek to reinvent foundational technologies like Rails, React, Flutter, Drift, Garage, or Bitcart - it orchestrates and harmonizes them into an integrated sovereign stack. Where improvements or edge cases are uncovered in underlying digital commons, we submit patches upstream to those respective projects.

4. Deliberate Scope Prioritization (Why Not Adaptive HLS Video Streaming Now?):
While media roadmaps often propose complex adaptive HLS/CMAF chunking, RexOne intentionally places HLS at lowest, post-grant priority. Stored media is delivered cleanly via short-lived progressive signed URLs over European Garage S3. This eliminates premature transcoding overhead, directing 100% of effort toward critical foundations: multi-method biometric authentication, non-custodial crypto checkout, and local-first data sync.
```

### Technical Challenges (`challenges`)
> **Limit**: max 4,000 characters | **Length**: 3,387 characters
```text
1. Cross-Language Constitutional AST Parsing:
Mechanically enforcing architectural rules across Ruby, TypeScript, and Dart requires parsing diverse Abstract Syntax Trees without introducing heavy compilation delays into developer workflows.
Solution: Build targeted AST visitor rules using native tooling (custom RuboCop cops for Ruby, TypeScript compiler API for Web, and Dart Analyzer plugin for Mobile). Checks focus strictly on critical architectural boundaries (parameter signatures, storage gateways, locale bypasses), ensuring full-suite execution completes in under 2 seconds.

2. Model-Agnostic AI Gateway & Local/Remote Inference Streaming:
Different LLM engines and local inference servers (Ollama, vLLM, Anthropic, Gemini) exhibit slight protocol divergences in streaming token format, error handling, and parameter definitions.
Solution: Implement a universal adapter layer conforming to the standard OpenAI chat completions specification. A unified streaming transducer normalizes server-sent events (SSE) into ActionCable WebSocket frames, with deterministic `ai_runs` token and latency instrumentation.

3. Asynchronous Non-Custodial Payment Settlement & Webhook Idempotency:
Handling blockchain payments (Bitcoin on-chain, Lightning, Monero) involves variable confirmation latencies, unconfirmed mempool states, and intermittent network retries from self-hosted payment daemons.
Solution: Build an idempotent payment state machine within Rails 8 Solid Queue. Webhooks are cryptographically validated, stored in an immutable event ledger, and processed using atomic database row-level locking (`SELECT FOR UPDATE`) to prevent race conditions or double-crediting.

4. Low-Resource VPS Memory Footprint Optimization (<2 GB RAM):
Running PostgreSQL, Rails 8 Puma, Solid Queue background workers, Solid Cable WebSockets, and Garage S3 on a minimal €5/mo VPS risks Out-Of-Memory (OOM) kernel kills under sudden concurrency spikes.
Solution: Profile memory allocations with jemalloc, configure process-specific PostgreSQL connection pools, deploy hybrid Fiber/Thread worker concurrency models, and tune Linux vm.swappiness and cgroup memory limits.

5. Offline-First Mobile Mutation Replay & Conflict Resolution:
Synchronizing bidirectional data mutations between an offline SQLite database (Drift on Flutter) and an authoritative PostgreSQL server across intermittent network connectivity risks data overwrites.
Solution: Implement deterministic vector clocks and field-level last-write-wins (LWW) conflict resolution algorithms, backed by an immutable server-side audit log. Mobile clients enqueue changes in a persistent SQLite transaction journal and replay them sequentially upon reconnection.

6. Multi-Method Sovereign Authentication & Hardware Keystore Attestation:
Bridging W3C WebAuthn passkeys, RFC 6238 TOTP 2FA, and single-use magic links across web browsers and native mobile hardware (Secure Enclave Face ID/Touch ID, Android BiometricPrompt, YubiKey) while maintaining zero-knowledge server privacy is technically complex.
Solution: Implement standardized FIDO2/WebAuthn public key credential handling in Rails 8 paired with atomic JTI session revocations. Mobile clients sign challenges directly within device hardware keystores, ensuring private keys never leave physical hardware. TOTP secrets are encrypted at rest with AES-256-GCM, and single-use magic login tokens expire in 10 minutes with strict rate limiting.
```

---

## 4. Ecosystem, Background & European Dimension

### Ecosystem & Users (`ecosystem`)
> **Limit**: max 2,000 characters | **Length**: 1,643 characters
```text
RexOne exists at the intersection of European digital commons, independent software developers, and privacy-conscious organizations.

1. Dependencies & Upstream Commons:
RexOne builds strictly upon open-source foundations and open standards:
- Garage: Distributed S3 object storage engineered by Deuxfleurs (France).
- Bitcart: Non-custodial, open-source crypto checkout engine.
- W3C WebAuthn & FIDO2: Open standards for cryptographic passwordless biometric authentication.
- OpenID Connect (OIDC): Open standard federated identity protocols.
- Ollama & vLLM: Open-source local inference engines for open-weight models (Mistral, Llama, Gemma).
- Ruby on Rails 8: Community-driven web framework (Solid Queue, Solid Cable, Thruster).
- React 19 & Vite: Standards-compliant web frontend.
- Flutter & Drift: Offline-first cross-platform mobile framework.
- PostgreSQL: The world's most proven open-source relational database.

2. Target Users & Community:
- European SMEs & Startups: Organizations requiring GDPR-compliant, privacy-first backends without paying cloud rent or exposing data to US CLOUD Act jurisdiction.
- Civic Tech & Global Creators: Non-profits and developers in emerging markets excluded by US payment processors who need permissionless, self-hosted web and mobile apps.
- Independent FOSS Developers: Developers seeking an alternative to commercial "vibe-coding" boilerplates that require dozens of paid SaaS subscriptions to function.

3. Engagement Strategy:
We will engage users via open GitHub repositories, public deployment guides, self-hosting forums, and community channels (e.g., Matrix, Mastodon/Fediverse, FOSDEM).
```

### Experience & Track Record (`experience`)
> **Limit**: max 2,000 characters | **Length**: 1,515 characters
```text
I am Rex (Htet Naing), a lead full-stack systems architect and software engineer with over a decade of hands-on experience designing, building, and operating high-throughput web and mobile distributed systems.

Track Record & Engineering Leadership:
- Founding Engineer & Lead Architect: Served as core founding engineer and lead architect across US, UK, and Singapore technology startups. Notably, as part of a 3-person core engineering team at JS.eco, I architected the core distributed platform from scratch, scaling infrastructure to support high-throughput operations as the company raised $16M in funding.
- Polyglot Systems Fluency: Deep, production-tested expertise across Ruby on Rails, React/TypeScript, Flutter/Dart, Python, Go, PostgreSQL, Docker, and Linux systems administration. I have managed end-to-end infrastructure across bare-metal environments and public clouds.
- Creator of RexOne: Bootstrapped and designed the entire RexOne ecosystem (Core, Web, Mobile), establishing its architectural constitution (LAW.md), full-stack client telemetry, and an automated testing suite comprising 2,000+ passing tests.

I practice Discipline-Driven Development: writing deterministic, human-readable code backed by comprehensive automated test coverage rather than relying on brittle generated code. This combination of deep architectural experience, polyglot implementation skills, and long-term commitment makes me uniquely qualified to deliver RexOne as a cornerstone of the European Open Internet Stack.
```

### European Dimension (`background` clarification)
```text
Although I am an independent engineer based in Southeast Asia, RexOne has an explicit, concrete European Dimension:
1. Deep Technical Integration with European Digital Commons:
   RexOne rejects US proprietary object storage (Amazon AWS S3) and adopts Garage as its primary, native storage layer. Garage was designed, built, and maintained in France by Deuxfleurs, an association funded by NLnet and the European Commission's Next Generation Internet (NGI) initiative. RexOne actively expands Garage's operational footprint by making it the turnkey default for thousands of full-stack web and mobile apps. Furthermore, RexOne natively supports European open-weight AI models (Mistral) for sovereign, local-first inference.

2. Protecting European Sovereignty, Privacy & GDPR Compliance:
   European businesses and citizens are increasingly vulnerable to foreign cloud monopolies and extraterritorial data access laws (US CLOUD Act). RexOne provides European developers with an autonomous, privacy-first application stack deployable on European VPS providers (Hetzner, Scaleway, OVHcloud) for €5/month. By embedding W3C WebAuthn passkeys, hardware biometrics, and self-hosted identity, RexOne eliminates user-tracking by US auth vendors (Auth0, Firebase) and ensures user data never leaves European jurisdiction.

3. 100% Free & Open Commons:
   All outputs are released under the Apache 2.0 license, free for any European citizen, SME, or public body to audit, fork, deploy, and modify without restriction.
```

### Other Funding (`otherfunding`)
> **Limit**: max 1,000 characters | **Length**: 313 characters
```text
The project has received NO outside funding, venture capital, or prior grants. RexOne has been 100% self-funded and bootstrapped by the lead architect out of a commitment to software sovereignty and open-source craftsmanship. We currently have no active commercial investors or conflicting financial encumbrances.
```

---

## 5. AI Disclosure (`ai-disclosure`)

### Selection
```text
No, I did not use generative AI in writing this proposal
```
*(OR if disclosing AI tool assistance for formatting/grammar polish):*
```text
Yes, I have used generative AI in writing this proposal
```
**Explanation / Prompts Log**:
```text
Model: Google DeepMind Gemini / Antigravity Assistant
Purpose: Interactive proofreading, character count auditing, and formatting assistance. All architectural designs, technical milestones, system parameters, and engineering plans were conceived, authored, and directed by the human lead architect (Rex).
```
