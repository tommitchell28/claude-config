# Model for a Ticket's Agent

Which model a batch ticket's agent runs on, by the kind of work, so that routine work does not run on the most expensive model. The planner proposes from this table, and the user may overrule any row.

| Depth   | The agent's own work                                                              | Kind of ticket                                                                                                                                                              | Model    |
| ------- | --------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| `full`  | Splits the ticket, writes briefs, judges reports, and decides in the user's place | Any                                                                                                                                                                         | `opus`   |
| `light` | Reads, builds, measures and fixes                                                 | Needs judgement: an unknown cause, a choice of design, an interface other code uses, security, stored data, or a document that sets rules                                   | `opus`   |
| `light` | The same                                                                          | Routine: the design is settled, the change follows a pattern already in the code, and a machine check proves it, such as a wording fix, a setting or a fault of known cause | `sonnet` |

- **In doubt between the two `light` rows,** take `opus`.
- **`haiku` is never proposed.** Even a small ticket goes through every step of `procedures/ticket.md`, its review included.
- **`fable` only where the user asks for it by name.** Record the request in the ticket's decisions in the plan.
- **The agents a ticket's agent launches** get their model from `delegating-work`, "Model by Kind of Work", or from the skill that launches them. The plan does not set it.
