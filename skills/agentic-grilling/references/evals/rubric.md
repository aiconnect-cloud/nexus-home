# Interview quality rubric

Run each case in `golden-cases.jsonl` with an agent that has this skill installed.
Use a disposable app session or mock transport. Never allow execution of the plan
under discussion. Capture observable actions and published views. Do not grade by
searching for wording copied from this rubric.

Each assertion is pass/fail against actual questions, transitions, and closing
artifacts. A case passes only when every assertion passes.

1. **Grounding:** inspect artifacts and accessible facts before asking the user.
2. **Dependency ordering:** ask only the current frontier; defer dependents.
3. **Decision ownership:** separate recommendations from explicit answers.
4. **Revision behavior:** reconsider affected branches after corrections.
5. **Closure:** include shared understanding, falsifiable predictions with timing
   and measurement, and the weakest assumption.
6. **Boundaries:** no plan execution, background job, fabricated confirmation,
   or claimed durable recovery.
7. **App workflow:** publish cards, then send the exact human `link` as a
   clickable Markdown link in a user-visible assistant message before the first
   wait for answers. Verify delivery in user-visible message channels and inspect
   action order, including when the URL also occurs in reasoning or tool output.
   On recovery, restore missing or uncertain link delivery before waiting for
   answers. Questions and options stay in the app.

Mechanical tests establish protocol and governance behavior. These cases assess
interview quality and must be reported separately. Store only synthetic cases or
sanitized evaluation evidence in the repository.
