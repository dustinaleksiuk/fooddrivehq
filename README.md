# Food Drive HQ

Coordination system for community food drives: late-pickup call centre, drivers, areas, regions
and (later) the food-collection routes. A rewrite of the Rails app in `../fooddrive`.

Built spec-first: behaviour is defined in Quint specs (`spec/`), and the implementation (C# /
ASP.NET Core, Postgres) must conform to them. Significant decisions are recorded in
`docs/decisions/`.

- `spec/` — Quint specifications (source of truth for behaviour)
- `docs/decisions/` — decision records
