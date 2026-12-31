import { readTeamUsage } from "./usage.ts";

function assertEquals(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `Received ${JSON.stringify(actual)}, expected ${
        JSON.stringify(expected)
      }`,
    );
  }
}

Deno.test("read v2 team usage once, preserving the existing balance and billing columns", async () => {
  let calls = 0;
  const result = await readTeamUsage("test-key", (input, init) => {
    calls++;
    assertEquals(
      String(input),
      "https://api.firecrawl.dev/v2/team/credit-usage",
    );
    assertEquals(init?.method ?? "GET", "GET");
    assertEquals(
      new Headers(init?.headers).get("authorization"),
      "Bearer test-key",
    );
    assertEquals(init?.redirect, "error");
    assertEquals(init?.signal instanceof AbortSignal, true);
    return Promise.resolve(Response.json({
      success: true,
      data: {
        remainingCredits: 173,
        planCredits: 500,
        billingPeriodEnd: "2027-01-06T18:12:16.000Z",
      },
    }));
  });
  assertEquals(calls, 1);
  assertEquals(result, {
    ok: true,
    row: {
      remaining_credits: 173,
      plan_credits: 500,
      billing_period_end: "2027-01-06T18:12:16.000Z",
    },
  });
});

Deno.test("a real zero is readable without optional billing metadata", async () => {
  const result = await readTeamUsage(
    "test",
    () =>
      Promise.resolve(
        Response.json({ success: true, data: { remainingCredits: 0 } }),
      ),
  );
  assertEquals(result, {
    ok: true,
    row: { remaining_credits: 0, plan_credits: null, billing_period_end: null },
  });
});

Deno.test("unreadable balances never turn into a zero row or leak response text", async () => {
  const fixtures = [
    { success: false, data: { remainingCredits: 9 } },
    { success: true, data: { remaining_credits: 9 } },
    { success: true, data: { remainingCredits: null } },
    { success: true, data: { remainingCredits: "90" } },
    { success: true, data: { remainingCredits: -1 } },
    { success: true, data: { remainingCredits: 3, planCredits: "bad" } },
    { success: true, data: { remainingCredits: 3, billingPeriodEnd: "bad" } },
  ];
  for (const fixture of fixtures) {
    const result = await readTeamUsage(
      "test",
      () => Promise.resolve(Response.json(fixture)),
    );
    assertEquals(result.ok, false);
    assertEquals("row" in result, false);
  }
  for (const status of [401, 410, 429, 500]) {
    const result = await readTeamUsage(
      "test",
      () => Promise.resolve(new Response("private", { status })),
    );
    assertEquals(result, {
      ok: false,
      status,
      error: "credit usage unavailable",
    });
  }
  for (
    const request of [
      () => Promise.reject(new Error("private")),
      () => Promise.resolve(new Response("private")),
    ]
  ) {
    const result = await readTeamUsage("test", request);
    assertEquals(result, {
      ok: false,
      status: 0,
      error: "credit usage read failed",
    });
  }
});
