# 0004: Phases and schedules at the organization level

Date: 2026-12-12. Status: accepted. Supersedes the phase parts of 0003 and settles its OPEN
items.

## Context

0003 tied phone line messages to event phases and left four details open. While settling
them, a larger issue came up: in Rails the Twilio number points at an event, so every year
someone has to change the callback URL after creating the new event. An Off-season phase
also makes no sense on an event, because between drives there is no event. Only one event is
alive at a time, so the organization can own the phase and the phone configuration.

## Decision

- **D1: The organization owns the phase.** Each organization has exactly one phase:
  Upcoming, Open, Closed or Off-season. Upcoming, Open and Closed have a current event. In
  Off-season there is no current event. An organization has at most one current event.
- **D2: The Twilio number points at the organization, year-round.** The system finds the
  current event itself. No TwiML Bins and no yearly callback changes.
- **D3: Phone configuration is per organization, one per phase, reused every year.** For
  each phase:
  - whether calls are accepted. If not, the call is answered and hung up (no busy signal);
  - what callers hear: robot voice reading text, or an uploaded audio file;
  - the text reply: none, or a configured message. Set separately from calls.
  Only Open records voicemails and creates pickups (0002 D4). To change a message, edit the
  phase's configuration. There are no per-event overrides; maybe a future feature.
- **D4: Events carry the dates.** Each event has three optional dates: Open at, Closed at,
  Off-season at. They must be in this order (checked on save). There is no "Upcoming at",
  because creating the event starts Upcoming.
- **D5: Dates always win.** Each date fires once and sets its phase, whatever the current
  phase is. To stop a date from firing, clear it. When a manual move would be undone by a
  date still to come, the form warns and offers to clear that date.
- **D6: Manual moves are free among Upcoming, Open and Closed**, in any direction (for
  example opening to test the phone line, then going back to Upcoming).
- **D7: Off-season ends the event, one way.** Moving to Off-season (by hand or by date)
  ends the current event, freezes its stats (see 0005) and purges donor personal data. A
  manual move asks "are you sure?" first. The only way out of Off-season is to create a new
  event, which starts in Upcoming.
- **D8: Purge.** It removes donor addresses, phone numbers, recordings and texts, and keeps
  counts and outcomes for stats. It runs automatically on entering Off-season, and an admin
  can also run it by hand in Closed. It never runs in Upcoming or Open. If the drive is
  reopened after a manual purge, new pickups work normally and purged ones stay purged.

## Consequences

- Spec: a phase model with invariants: at most one current event per organization; phase
  and current event agree (D1); event dates are in order (D4); pickups are created only in
  Open, on the current event; no unpurged donor data on an ended event.
- The "the food drive is over" response in 0002 D4 becomes "whatever the current phase is
  configured to say".
- Organization admins (and platform admins) manage phases, dates and phone configuration.
