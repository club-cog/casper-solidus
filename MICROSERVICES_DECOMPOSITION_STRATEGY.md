# Microservices Decomposition Strategy

**Repository:** `club-cog/casper-solidus` (Solidus / Spree e-commerce Rails monolith)
**Status:** Planning document. No code has been extracted. This document defines the target architecture, the seams, and a phased strangler-fig plan.
**Audience:** Engineers (and follow-up Devin sessions) who will implement each phase.

---

## 1. Executive summary

Casper-Solidus is a mature Solidus/Spree monolith composed of five Rails engines
(`core`, `api`, `backend`, `frontend`, `sample`). Almost all business logic and data live in
`core` (~130 `Spree::*` models, ~297 migrations, ~94 tables). The domain graph is **highly
connected and centered on `Spree::Order`**, with several deliberately-polymorphic shared tables
(`spree_adjustments`, `spree_payments.source`, `spree_inventory_units`) and heavy **synchronous
cross-domain orchestration** in the order state machine, `OrderUpdater`, and `OrderContents`.

Because of this, a "big-bang" split is high-risk. We recommend a **strangler-fig** approach:

1. Keep the monolith as the running system and the initial write authority.
2. Do enabling work first (module boundaries, characterization tests, an events/outbox spine,
   modern CI) so extraction is measurable and reversible.
3. Extract capabilities in order of **(low coupling + high value + safe rollback)** first, starting
   with a **read-only Catalog query service**, then a **stateless Tax service**, then **Payments**,
   then **Inventory/Availability**, then **Promotions**, then **Shipping/Fulfillment**.
4. Treat **Orders/Checkout as the last thing to move** — it becomes the orchestrator (saga
   coordinator) that the other services grow around, and it retains ownership of the
   `spree_adjustments` ledger as the local materialization of externally-computed amounts.

Each phase below is scoped small enough to be implemented as a single follow-up session with
explicit success criteria and a rollback path (a feature flag that reverts to in-monolith logic).

---

## 2. Domain map

Business domains and their principal `Spree::*` models (all under `core/app/models/spree/` unless
noted). "Aggregate root" is the model other services should address by stable ID.

### Catalog / Products (aggregate root: `Product`, SKU root: `Variant`)
`product.rb`, `variant.rb`, `price.rb`, `taxon.rb`, `taxonomy.rb`, `classification.rb`,
`property.rb`, `product_property.rb`, `option_type.rb`, `option_value.rb`, `product_option_type.rb`,
`option_values_variant.rb`, `image.rb`, `asset.rb`, `prototype.rb` + prototype joins,
`variant_property_rule*.rb`. Config FKs into Tax (`tax_category`) and Shipping (`shipping_category`).

### Orders / Checkout (aggregate root: `Order`)
`order.rb`, `order/checkout.rb` (state machine), `order/payments.rb`, `line_item.rb`,
`order_promotion.rb`, `order_stock_location.rb`, `line_item_action.rb`. Orchestration services:
`order_updater.rb`, `order_contents.rb`, `order_inventory.rb`, `order_shipping.rb`,
`order_update_attributes.rb`, `order_capturing.rb`, `order_merger.rb`, `order_mutex.rb`.

### Payments (aggregate root: `Payment`)
`payment.rb`, `payment/processing.rb`, `payment_method.rb`, `payment_method/*`, `credit_card.rb`,
`payment_capture_event.rb`, `payment_create.rb`, `refund.rb`, `refund_reason.rb`, `log_entry.rb`,
`store_payment_method.rb`. Store-credit ledger: `store_credit.rb`, `store_credit_event.rb`,
`store_credit_category.rb`, `store_credit_type.rb`, `store_credit_update_reason.rb`. Gateway
infra via ActiveMerchant.

### Inventory / Stock (aggregate root: `StockLocation` + `StockItem`)
`stock_location.rb`, `stock_item.rb`, `stock_movement.rb`, `stock_transfer.rb`, `transfer_item.rb`,
`user_stock_location.rb`, and `stock/` services (`quantifier.rb`, `coordinator.rb`, `packer.rb`,
`package.rb`, `inventory_unit_builder.rb`, `availability_validator.rb`, `adjuster.rb`).
Note: `inventory_unit.rb` is a **fulfillment** record (per-order), not a stock-level record.

### Shipping / Fulfillment (aggregate root: `Shipment`)
`shipment.rb`, `shipping_method.rb`, `shipping_rate.rb`, `shipping_category.rb`, `carton.rb`,
`shipping_rate_tax.rb`, `shipping_manifest.rb`, join models `shipping_method_category.rb`,
`shipping_method_zone.rb`, `shipping_method_stock_location.rb`. Fulfillment also owns
`inventory_unit.rb`, `unit_cancel.rb`, and Returns (`return_authorization.rb`, `return_item*`,
`customer_return.rb`, `exchange.rb`, `reimbursement*`, `returns_calculator.rb`).

### Promotions (aggregate root: `Promotion`)
`promotion.rb`, `promotion_rule.rb`, `promotion_action.rb`, `promotion_code.rb`,
`promotion_category.rb`, `order_promotion.rb`, `product_promotion_rule.rb`,
`promotion_rule_taxon.rb`, `promotion_rule_user.rb`, `promotion/actions/*`, `promotion_handler/*`,
`promotion_chooser.rb`, `promotion_builder.rb`.

### Tax (aggregate root: `TaxRate` + `Zone`)
`tax_rate.rb`, `tax_category.rb`, `zone.rb`, `zone_member.rb`, `country.rb`, `state.rb`,
`shipping_rate_tax.rb`, and `tax/` services (`item_adjuster.rb`, `order_adjuster.rb`,
`shipping_rate_taxer.rb`, `tax_location.rb`).

### Users / Identity / Auth (aggregate root: host `Spree.user_class`)
The concrete user model is **already externalized** via `Spree::UserClassHandle` /
`Spree.user_class` (host app / `solidus_auth_devise`). Core identity models: `address.rb`,
`user_address.rb`, `role.rb`, `role_user.rb`, `ability.rb` (CanCanCan), `wallet/`. Authorization via
`core/lib/spree/core/role_configuration.rb` + `core/lib/spree/permission_sets/`.

### Admin (engine, not a data domain)
`backend/` engine. Broad cross-domain **client** of every core domain (controllers/views for
products, orders, payments, promotions, stock, shipping, tax, users, returns). Decomposes into
per-domain admin UIs / a Backend-for-Frontend, not into its own data store.

### Shared cross-cutting
`Spree::Store` (`store.rb`), `Spree::StateChange` (`state_change.rb`, polymorphic audit),
`Spree::Adjustment` (`adjustment.rb`, polymorphic price-modifier ledger), `Spree::Preference`,
`app_configuration.rb`.

---

## 3. Coupling analysis (the seams)

### 3.1 The order hub
`Spree::Order` is the broadest coupling point. Direct/indirect edges:

- **→ Users/Identity:** `belongs_to :user / :created_by / :approver / :canceler` (via
  `UserClassHandle`), `belongs_to :bill_address / :ship_address` (`Spree::Address`).
- **→ Catalog:** `has_many :line_items`, `has_many :variants, through: :line_items`,
  `has_many :products, through: :variants`.
- **→ Payments:** `has_many :payments`, `has_many :refunds, through: :payments`.
- **→ Inventory/Fulfillment:** `has_many :inventory_units`, `has_many :shipments`,
  `has_many :cartons, through: :inventory_units`, `has_many :order_stock_locations`,
  `has_many :stock_locations, through: :order_stock_locations`.
- **→ Promotions/Tax:** `has_many :order_promotions`/`:promotions`, `has_many :adjustments`,
  `:line_item_adjustments`, `:shipment_adjustments`, `:all_adjustments`.
- **→ Returns:** `has_many :return_authorizations`, `:reimbursements`.

### 3.2 The polymorphic shared tables (hardest seams)
- **`spree_adjustments`** — `adjustable` polymorphic over Order/LineItem/Shipment; `source`
  polymorphic over `PromotionAction`, `TaxRate`, `UnitCancel`, returns. **One table represents
  promotion discounts, taxes, shipping discounts, and cancellation/return credits.** This is the
  single most important seam: promotions, tax, shipping, and returns all *write* it, and
  `OrderUpdater` *reads/aggregates* it into order totals.
- **`spree_payments.source`** — polymorphic over `CreditCard`, `StoreCredit`, etc.
- **`spree_inventory_units`** — simultaneously references `variant`, `order`, `line_item`,
  `shipment`, `carton`, `return_authorization`. Straddles Catalog + Orders + Shipping + Returns.

### 3.3 Synchronous cross-domain orchestration
These are call-path seams, not just FK seams — they mutate multiple domains in one transaction:

- **`OrderUpdater#update`** — recalculates item/adjustment/payment/shipment totals + payment_state +
  shipment_state in one pass. Crosses Orders, Payments, Shipping, Promotions, Tax.
- **`OrderContents`** — cart mutations create/adjust line items, create `OrderStockLocation`, refresh
  shipments, run `PromotionHandler::Cart`, then `OrderUpdater`.
- **`LineItem` callbacks** — `after_save/before_destroy :update_inventory` → `OrderInventory#verify`
  creates/destroys inventory units and calls `stock_location.unstock/restock`. **A cart write can
  synchronously mutate stock.**
- **`Variant` callback** — `after_create :create_stock_items` (Catalog write creates Inventory rows);
  `StockItem after_touch { variant.touch }` (Inventory write touches Catalog).
- **Checkout state machine** (`order/checkout.rb`) — transitions synchronously create shipments +
  rates (delivery), create tax charges + assign cards + add store credit (payment), validate/ensure
  inventory units and apply promotions (complete). `finalize!` finalizes adjustments, updates
  shipments/state, sends confirmation email.
- **`Payment` callbacks** — `after_save :update_order`, `after_create :create_eligible_credit_event`,
  `after_create :invalidate_old_payments`.
- **`Shipment` transitions** — `after_ship/after_cancel/after_resume` restock/unstock inventory.

### 3.4 Coupling / ownership summary table

| Domain | Aggregate root | Fan-in (who reads it) | Fan-out (what it reaches into) | Shared/contended tables | Extraction risk | Recommended order |
|---|---|---|---|---|---|---|
| **Catalog** | Product / Variant | Orders, Inventory, Promotions, Tax, Storefront, Admin (very high) | Tax (`tax_category`), Shipping (`shipping_category`) — config only | `spree_variants`, `spree_prices` (read-heavy) | **Low (reads) / Med (writes)** | **1 (reads)** |
| **Tax** | TaxRate / Zone | Orders, Line items, Shipments | Catalog (`tax_category`), Geo (`zone`/country/state) | writes `spree_adjustments`, `spree_shipping_rate_taxes` | **Low–Med** (stateless calc) | **2** |
| **Payments** | Payment | Orders, Admin | Orders (`update_order`), Store credit, User | `spree_payments`, `spree_payments.source`, `spree_adjustments` (offsets) | **Med** (clean gateway, PCI value) | **3** |
| **Identity** | `Spree.user_class` | Orders, Payments, Promotions, Stock | none downstream | `spree_addresses`, `spree_roles_users` | **Low–Med** (already externalized) | **parallel track** |
| **Inventory** | StockLocation / StockItem | Checkout availability, Fulfillment | Catalog (`variant`) | `spree_stock_items`, `spree_inventory_units` | **Med–High** (oversell, sync unstock) | **4** |
| **Promotions** | Promotion | Orders, Cart | Catalog, Taxon, User (rules); **writes** Order/LineItem/Shipment adjustments | `spree_adjustments` (write) | **High** | **5** |
| **Shipping / Fulfillment** | Shipment | Orders, Admin | Orders, Inventory, Tax, Promotions | `spree_shipments`, `spree_inventory_units`, `spree_adjustments` | **High** | **6** |
| **Orders / Checkout** | Order | everything | everything (orchestrator) | `spree_orders`, `spree_line_items`, `spree_adjustments` | **Highest (hub)** | **last / becomes orchestrator** |
| **Admin** | — (engine) | — | all domains (UI client) | none of its own | n/a (BFF, not data) | per-domain, alongside each service |

### 3.5 Prioritized module list (what to extract, in order)

1. **Catalog Read/Query Service** — highest traffic, read-only, safe rollback. *(Phase 1)*
2. **Tax Calculation Service** — stateless compute, clean input/output contract. *(Phase 2)*
3. **Payments Service** — clear gateway boundary, PCI isolation value. *(Phase 3)*
4. **Identity/Auth Service** — low-coupling; already externalized; can run as a parallel track anytime after Phase 0.
5. **Inventory & Availability Service** — needs reservation/outbox to avoid oversell. *(Phase 4)*
6. **Promotions Service** — computes discount intents; order still materializes adjustments. *(Phase 5)*
7. **Shipping/Fulfillment Service** — deeply order-coupled; extract late. *(Phase 6)*
8. **Orders/Checkout** — remains the orchestrator; extracted last if at all. *(Phase 7)*

---

## 4. Cross-cutting architectural decisions

These apply to every extraction and are established in Phase 0.

- **Strangler-fig + anti-corruption layer (ACL).** For each domain we introduce a Ruby seam class
  in the monolith (e.g. `Casper::Catalog::Gateway`) that today calls the in-process Spree code and
  later calls the remote service. Callers depend on the gateway, never on the remote transport. Every
  gateway has a **feature flag** to switch monolith ↔ service and to fall back on error.
- **Stable public IDs.** Cross-service references must use stable public identifiers (UUID or public
  token), never internal auto-increment PKs. Phase 0 adds public IDs to the models that become
  service boundaries (variant, order, payment, promotion, stock location).
- **Transactional outbox + event bus.** Writes that other domains care about emit domain events via
  an outbox table written in the same DB transaction, relayed to a broker (Kafka/SNS-SQS/Rabbit).
  Events: `catalog.variant_changed`, `catalog.price_changed`, `order.placed`, `order.completed`,
  `payment.authorized/captured/refunded/failed`, `inventory.stock_changed/reserved/committed`,
  `promotion.activated`. Consumers keep read-model projections in sync (eventual consistency for
  display; synchronous API calls only where correctness demands it, e.g. inventory reservation and
  payment capture at checkout).
- **The `spree_adjustments` ledger stays with Orders.** Promotions, Tax, and Shipping services
  **compute** amounts (discount/tax/shipping "intents"); the Order domain **materializes** them as
  adjustments and aggregates totals. This avoids distributed writes to a shared polymorphic table and
  keeps `OrderUpdater` correct.
- **Consistency model.** Checkout completion uses a **saga** (reserve inventory → authorize payment →
  place order → capture → commit inventory), with compensating actions on failure. Display paths
  (catalog, availability, price) tolerate eventual consistency.
- **Contracts.** Prefer gRPC/protobuf or OpenAPI-described REST + JSON; version every contract;
  publish consumer-driven contract tests (e.g. Pact) between the monolith gateway and each service.

---

## 5. Phase 0 — Enabling work (no extraction)

**Goal:** make the monolith safe and measurable to strangle. Nothing is extracted; the app behaves
identically.

**Workstreams:**
1. **Modernize the toolchain & CI.** Ruby is pinned to **2.3.0** (`circle.yml`) — upgrade to a
   supported Ruby, move CI to a maintained runner (e.g. GitHub Actions), keep the per-gem
   `build-ci.rb`/`rake test_app` + RSpec flow, run gems in parallel, and decide the DB matrix
   (currently CircleCI=Postgres, Travis=MySQL+Postgres). Get a reliable green baseline.
2. **Characterization ("golden") tests.** Lock current behavior end-to-end before touching seams:
   full checkout happy path (cart→address→delivery→payment→confirm→complete), order state machine,
   payment authorize/capture/refund, inventory unstock/restock on ship/cancel, promotion + coupon
   discounts, tax + shipping-tax calculation, `OrderUpdater` totals. Capture representative order
   snapshots as fixtures for later parity testing.
3. **Module boundaries inside the monolith.** Introduce bounded-context packages (e.g. Packwerk
   packages, or namespaced modules) matching Section 2 domains; make dependencies explicit and drive
   boundary violations toward zero for the domains slated for early extraction (Catalog, Tax,
   Payments).
4. **Introduce the ACL gateway pattern** (in-process implementations first) for Catalog, Tax, and
   Payments so callers stop reaching into Spree internals directly.
5. **Events/outbox spine.** Add the outbox table + relay + broker wiring, and start emitting
   `catalog.*`, `order.*`, `payment.*`, `inventory.*` events from the monolith (consumed by nobody
   yet). This validates the event model with zero risk.
6. **Stable public IDs** on variant, order, payment, promotion, stock location.
7. **Observability.** Request tracing, per-domain metrics/dashboards, and per-gateway error rates so
   later cutovers are measurable.

**Success criteria:**
- CI is green on a supported Ruby with a documented single command; flaky tests quarantined.
- Characterization suite covers the flows above and runs in CI; order-snapshot fixtures exist.
- Packwerk (or equivalent) reports **zero** boundary violations for Catalog, Tax, Payments packages.
- ACL gateways exist for Catalog/Tax/Payments and all callers route through them.
- Outbox emits the listed events (verifiable in a test consumer); public IDs backfilled.

---

## 6. Phase 1 — Catalog Read/Query Service (first extraction)

**Why first:** highest read volume, read-only, **no order write-path changes**, trivial rollback.

**Scope:** a new service that serves product/variant/price/taxonomy **reads** for storefront + API.
The monolith remains the **write authority** for catalog data in this phase.

**Data ownership:** monolith still owns `spree_products/variants/prices/taxons/...`. The catalog
service maintains a **read-optimized projection** populated from `catalog.*` outbox events (with a
periodic reconciliation/backfill job). No dual-write.

**API contract (read-only):** `GetProduct`, `ListProducts` (filter/paginate), `GetVariant`,
`GetVariantPrices`, `GetTaxonomy/GetTaxon`, `SearchProducts`. Keyed by public IDs.

**Keep the monolith working:** storefront/API read paths call `Catalog::Gateway`, which routes reads
to the service behind a feature flag with **fallback to the monolith** on error/timeout; admin writes
stay in the monolith and emit events.

**Success criteria:**
- ≥ a target % of catalog reads served by the service with parity vs monolith (shadow-compare) and a
  latency budget met.
- Projection lag within SLO; reconciliation job detects/repairs drift.
- One-flag rollback verified.

---

## 7. Phase 2 — Tax Calculation Service (stateless)

**Why:** self-contained computation with a clean input→output contract; low write coupling.

**Scope:** owns tax configuration + calculation; returns tax **amounts**, does not write adjustments.

**Data ownership:** service owns `spree_tax_rates`, `spree_tax_categories`, `spree_zones`,
`spree_zone_members`, and geo (`spree_countries/states`). `tax_category` on products/variants becomes
a reference by public ID (Catalog holds the reference; Tax owns the definition).

**API contract:** `CalculateOrderTaxes(order_snapshot)` → per-line-item + per-shipment tax amounts
and rate metadata; `ValidateZone`, `ListTaxCategories`.

**Keep the monolith working:** `Spree::Tax::*` are wrapped by `Tax::Gateway`; it calls the service and
the **Order domain materializes the returned amounts into `spree_adjustments`** (ledger stays local).
Feature-flag with fallback to in-monolith calc; parity-test against Phase 0 order snapshots.

**Success criteria:** computed tax matches legacy within tolerance across recorded orders; shipping-rate
tax parity; latency budget; flagged rollout + rollback.

---

## 8. Phase 3 — Payments Service

**Why:** natural gateway boundary (ActiveMerchant), high value (PCI scope isolation), well-defined API.

**Scope:** owns payments, payment methods, tokenized cards, refunds, capture events, and the
store-credit ledger; performs all gateway interactions.

**Data ownership:** move `spree_payments` (+ polymorphic `source`), `spree_payment_methods`,
`spree_credit_cards`, `spree_refunds`, `spree_payment_capture_events`, store-credit tables to the
payments DB. The Order keeps **denormalized** `payment_total` / `payment_state`, updated via events
(replacing the synchronous `Payment#after_save :update_order`).

**API contract (idempotent, with idempotency keys):** `CreatePaymentIntent`, `Authorize`, `Capture`,
`Void`, `Refund`, `AddStoreCredit`; emits `payment.authorized/captured/voided/refunded/failed`.

**Keep the monolith working:** `Payments::Gateway` wraps `Spree::Payment` processing + `OrderCapturing`.
Checkout "authorize on confirm / capture on complete" becomes a saga step; `payment_state` is
reconciled from `payment.*` events (inbox pattern) with a reconciliation job. Feature-flag per gateway.

**Success criteria:** all gateway calls flow through the service; retries idempotent; PCI boundary
established; order `payment_state` reconciles with payment events under fault injection; rollback flag.

---

## 9. Phase 4 — Inventory & Availability Service

**Why here:** valuable but riskier — checkout currently decrements stock synchronously and oversell
must be prevented; needs the outbox/reservation spine from earlier phases.

**Scope & ownership split (important):**
- **Inventory service owns stock levels:** `spree_stock_locations`, `spree_stock_items`,
  `spree_stock_movements`, `spree_stock_transfers` + availability/reservation logic
  (`Stock::Quantifier`, `Stock::Coordinator` inputs).
- **`spree_inventory_units` stay with Orders/Fulfillment** — they are per-order fulfillment records,
  not stock levels. The service exposes **reservations**, not inventory units.

**API contract:** `CheckAvailability(variant_ids, qty)`, `Reserve(order_id, items, ttl)`,
`CommitReservation(order_id)`, `ReleaseReservation(order_id)`, `AdjustStock(location, variant, delta)`;
emits `inventory.stock_changed/reserved/committed/released`.

**Keep the monolith working:** replace synchronous `OrderInventory#verify` /
`stock_location.unstock/restock` inside `LineItem`/`Shipment` callbacks with `Inventory::Gateway`
calls: **reserve** at add-to-cart/checkout, **commit** on order complete/ship, **release** on
cancel/expire. Availability display reads the service (eventually consistent); reservation is
synchronous/strongly consistent. `Variant after_create :create_stock_items` becomes an event the
service consumes.

**Success criteria:** concurrency test shows **no oversell**; reservation TTL + release verified;
stock reconciliation vs legacy; ship/cancel restock parity; rollback flag.

---

## 10. Phase 5 — Promotions Service

**Why later:** promotions *write* adjustments across Order/LineItem/Shipment and read Catalog/Taxon/User
— high fan-out. We keep the write in Orders and move only the decision logic.

**Scope:** owns promotions, rules, actions, codes, categories, and eligibility evaluation.

**Data ownership:** service owns `spree_promotions`, `spree_promotion_rules/actions/codes/categories`
and join tables. `spree_orders_promotions` (the order↔promo link) and the resulting **adjustments stay
in the Order domain**.

**API contract:** `EvaluatePromotions(order_snapshot)` → list of discount **intents** (target =
order/line-item/shipment, amount, source promotion/code); `ApplyCoupon(code, order_snapshot)` →
eligibility + intents; `ValidateCode`.

**Keep the monolith working:** `PromotionHandler::Cart`/`Coupon` and `promotion/actions/*` are wrapped
by `Promotions::Gateway`; the Order domain materializes returned intents into `spree_adjustments` and
runs `OrderUpdater`. Parity-test discounts and coupon flows against Phase 0 snapshots. Feature flag.

**Success criteria:** discount + coupon + eligibility parity with legacy; adjustment ledger correct;
rollback flag.

---

## 11. Phase 6 — Shipping / Fulfillment Service

**Why last (before orders):** deeply coupled to order lifecycle, inventory, tax, and promotions.

**Scope:** shipping rate calculation + fulfillment. Consider splitting into (a) **Shipping rates**
(methods, categories, zones — a calculator, extractable earlier alongside Tax if desired) and
(b) **Fulfillment** (shipments, cartons, inventory units, returns/reimbursements — order-lifecycle bound).

**Data ownership:** rates config (`spree_shipping_methods/categories/rates` + joins) to the shipping
service; fulfillment tables (`spree_shipments`, `spree_cartons`, `spree_inventory_units`, returns)
move only once Orders is decomposed, since they share the order transaction and state machine.

**API contract:** `GetShippingRates(package)`, `CreateShipment`, `Ship`, `Cancel`, `BuildCartons`;
emits `shipment.shipped/canceled`. Shipment state transitions that restock inventory become
Inventory service calls/events.

**Success criteria:** rate parity; ship/cancel drive inventory correctly via events; returns/reimbursement
parity; rollback flag.

---

## 12. Phase 7 — Orders/Checkout as orchestrator (residual core)

**Outcome:** the monolith's `Order` becomes a thin **orchestrator / saga coordinator** composing
Catalog, Tax, Payments, Inventory, Promotions, and Shipping via APIs/events. It retains
`spree_orders`, `spree_line_items`, `spree_orders_promotions`, and the `spree_adjustments` ledger
(local materialization of externally-computed amounts). Checkout completion is the saga
(reserve → authorize → place → capture → commit → fulfill) with compensations. Extracting Orders into
its own deployable is optional; by this point the "monolith" is already just the order domain.

**Identity/Auth (parallel track):** because `Spree.user_class` is already externalized and identity has
low downstream coupling, an Identity service (users, roles, addresses, wallet) can be stood up any time
after Phase 0 without blocking the order-path phases. Orders/Payments/Promotions reference users by
public ID via an `Identity::Gateway`.

**Admin:** decompose the `backend/` engine into per-domain admin UIs (or a BFF) that consume the same
service APIs, retiring direct model access domain-by-domain as each service lands.

---

## 13. Per-phase implementation checklist (for follow-up sessions)

Each extraction phase should, at minimum:

1. Define/version the API contract + consumer-driven contract tests.
2. Stand up the service with its own datastore; migrate/backfill owned tables; keep public IDs stable.
3. Implement the ACL `*::Gateway` in the monolith with a feature flag and monolith fallback.
4. Wire outbox events produced/consumed; add a reconciliation job for any projection or denormalized field.
5. Shadow-run (compare service output to monolith) using Phase 0 snapshots until parity is proven.
6. Cut over behind the flag by percentage; monitor per-gateway error/latency dashboards.
7. Verify rollback; document the runbook; only then remove the in-monolith implementation.
