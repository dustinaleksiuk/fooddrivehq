# 0003: Phone line messages by event phase

Date: 2026-12-11. Status: accepted (details marked OPEN still to settle).

## Context

In Rails, admins manage "call responses" per event (one active at a time): what callers hear
(robot voice reading text, or an uploaded audio file), whether to offer a voicemail recording,
the reply to text messages, and whether texts create pickups. Before the drive the message
gives event information such as the date; after it, it says the drive is over and where to
take food. Off-season, Twilio "TwiML Bins" answer without the server. Dustin finds the current
options work well but wants less manual switching each year. Six months after a drive, a
"the drive is over" message is odd.

## Decision

- Phone line messages are configured at **organization** scope, one per **phase**, and the
  system picks the message from the current phase. No manual switching on the day.
- Phases: **Upcoming**, **Open**, **Closed** (the drive just ended), and a new **off-season**
  phase for the long gap between drives, so the "drive is over" message doesn't need to be
  edited months later. Messages are reused year to year.
- For each phase the organization chooses:
  - whether calls are **accepted** at all (if not, the line is effectively shut down);
  - what callers hear: **robot voice** (text read aloud) or an **uploaded audio file**
    (both kept from Rails);
  - the reply to text messages.
- Only **Open** takes voicemails and creates pickups (from calls, and from texts if enabled).
  This is decision 0002 D4.

## OPEN

- The name and trigger of the off-season phase: an event status set by an admin (e.g. after
  the post-drive data purge), or derived (no Upcoming/Open event and Closed for N days)?
- What "not accepting calls" means to the caller: Twilio rejects the call (busy signal), or
  answers and hangs up? And what happens to texts in that phase (no reply)?
- Whether a phase's message can be overridden for one specific event (e.g. this year's date
  in the Upcoming message), or the organization edits the Upcoming message each year.
- Does the Twilio number stay pointed at the server year-round (replacing TwiML Bins)?

## Consequences

- `spec/pickups.qnt` needs the phase model: `receiveCall`/`receiveText` create pickups only
  in Open (already true), plus an off-season phase and per-phase "accepts calls".
- A phone-line spec module (or a section of `pickups.qnt`) should cover which response a
  caller gets in each phase.
