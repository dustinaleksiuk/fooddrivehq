# 0022: How pages and emails are rendered

Date: 2026-12-20, amended 2026-12-21 (D1, D3, D4, consequences). Status: proposed.
Fills in 0001's "server-rendered pages with htmx where needed" before the first real pages
(sign-in chain step 4b: the email form, the code form, the "me" page).

## Context

ASP.NET Core offers three ways to write server-rendered HTML: Razor components (`.razor`),
Razor Pages (`.cshtml`), or HTML written by hand in C# strings (today's placeholder home page).

Razor components are also the basis of Blazor, which has two interactive modes. Blazor Server
keeps a WebSocket (SignalR) connection open for each open page and holds the page's state in
the server's memory; Blazor WebAssembly downloads the .NET runtime into the browser. Since .NET 8
the same components can also be rendered statically: the server renders HTML for a request,
sends it, and keeps nothing. Blazor Server would break 0007 (no state in process memory): a
deploy or restart would drop every open page, and two copies of the app would need sticky
sessions.

Dustin wants the app to feel modern (spinners while waiting, no full page reloads where they
jar) without needless complexity. That feel comes from htmx and CSS, whichever way the HTML
is written.

Emails start now too: the sign-in code email is plain text (0021). Dustin wants emails to
look good, in HTML.

## Decision

- **D1: Pages are Razor components rendered statically on the server,** returned from
  ASP.NET Core minimal-API endpoints as a `RazorComponentResult`. The endpoint binds the
  request (a form with `[FromForm]`), calls the module and passes the outcome to the
  component as parameters; the component only renders. A page is a component; so is each
  piece of a page that htmx asks for (a fragment), so a page and its fragments share one
  typed component and one set of parameters. Components aren't routed with `@page` and
  `MapRazorComponents` is not used: it would let components handle their own forms
  (`[SupplyParameterFromForm]`), against D7, and it serves `blazor.web.js`, against D2.
  Razor Pages and hand-written HTML strings are not used for pages.
- **D2: No interactive render modes,** ever: no Blazor Server, no Blazor WebAssembly, no
  `@rendermode`, and `blazor.web.js` is not served. Component event handlers such as
  `@onclick` do nothing in static rendering, so they are not used. A test fails the build if
  an interactive render mode is registered or `blazor.web.js` is served. Changing this needs
  a new decision record.
- **D3: htmx gives the interactivity:** swapping fragments, spinners (`hx-indicator`),
  disabling a button while its request runs (`hx-disabled-elt`), and `hx-boost` for
  navigation without full page reloads. htmx is served from the app itself, a pinned version
  checked into the repository, not from a CDN: no third party sees our visitors and the app
  doesn't depend on one being up. The version is htmx 4 (4.0.2 on 2026-12-21). In htmx 4 an
  attribute applies to the elements inside only when written with `:inherited`
  (`hx-boost:inherited="true"` on `<body>`), and `hx-disable` replaces htmx 2's
  `hx-disabled-elt`.
- **D4: Pages work without JavaScript.** Every form is a real form that posts and gets a
  full page back; htmx improves it where JavaScript runs. An endpoint answers with the
  fragment only when htmx asks to swap part of the page (the header `HX-Request-Type:
  partial`), and with the whole page otherwise. Boosted links and forms (`hx-boost`) also
  come from htmx, but they replace the whole `<body>`, so they get the whole page
  (`HX-Request-Type: full`). Such responses carry `Vary: HX-Request-Type`, so no cache
  serves a fragment as a page or the other way round. Most of this comes free with
  `hx-boost`, and it keeps the pages usable on old phones and testable with plain HTTP
  requests.
- **D5: Emails are HTML, with a plain-text alternative.** Each email's HTML body is a Razor
  component, rendered with `HtmlRenderer` (no web request needed) inside a shared email
  layout. Email clients support far less than browsers, so the layout uses simple tables and
  inline styles. Each email also gets a plain-text version, sent together with the HTML as
  `multipart/alternative`, for clients that show only text and because spam filters
  distrust HTML-only mail.
- **D6: An email is rendered once, when it is written to the outbox.** The outbox stores
  the subject, the text body and the HTML body as they will be sent, so every retry sends
  exactly the same message (0012) and the worker needs no templates or data from other
  modules.
- **D7: The pages hold no business logic.** An endpoint reads the request, calls a module's
  operation (the same operations the trace replay drives, 0013), and picks a component to
  show the result. Permission checks, the rules the specs describe, and the data live in the
  modules, never in a component or endpoint. So a different front end later (a JavaScript
  app, a mobile app, the MCP server in the backlog) would replace or sit beside the Web
  project's pages and call the same operations, through JSON endpoints written then. None
  is built now.

## Consequences

- One way of writing HTML for pages, fragments and emails, with parameters the compiler
  checks: a missing or misspelt parameter fails the build (warnings are errors). Components
  can be rendered in unit tests without starting the web server.
- Most Blazor documentation and examples assume interactive mode. Code written from them
  (by people or AI) can compile and do nothing; D2's test and code review catch it.
- Forms post to minimal-API endpoints with `[FromForm]`, which check ASP.NET Core's
  antiforgery token. Each form carries the token in a hidden field; the page layout also
  puts it in `hx-headers:inherited` on `<body>`, so an htmx request that isn't a form
  (an `hx-post` button) carries it too. Fewer examples exist for htmx with components than
  for Razor Pages.
- htmx 4 swaps error responses (4xx, 5xx) into the page by default, unlike htmx 2, so an
  endpoint's error answer must be a page or fragment fit to show.
- `messaging.messages` gets an HTML body column beside the text body, and the SMTP sender
  sends both (step 4b). `spec/messaging.qnt` doesn't model bodies, so the spec is unchanged.
  An outbox holding rendered HTML makes the open question of outbox retention (PLAN.md) a
  little weightier, not different.
- Code review checks D7: logic found in a component or endpoint moves into its module.
- How the pages look is decided in 0023.
