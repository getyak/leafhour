# Mac reading conversation recovery

An open reading conversation refreshes its saved account history when the reading window becomes active again. A locally submitted question is recovered only from a terminal record for the same request, edition, passage, text, and frozen reading scope. The draft for the next question stays in the composer.

The local macOS suite passed 12 tests. Its affected test covers an exact saved reply, changed text, changed scope, and an acknowledged cancellation. The fixture verifies the history request is an account-scoped GET.

In a signed local macOS build with a synthetic account, the test server saved the submitted answer and responded with HTTP 503. After hiding and activating the actual reading window, the original turn displayed the recovered answer and the next unsent question remained in the composer. The request log contained one POST and one additional history GET on return.
