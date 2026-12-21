// The balance check is a free team account read. Never request a scrape here.
type Usage = {
  remaining_credits: number;
  plan_credits: number | null;
  billing_period_end: string | null;
};

type Result =
  | { ok: true; row: Usage }
  | { ok: false; status: number; error: string };

function credits(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value >= 0;
}

export async function readTeamUsage(
  key: string,
  request: typeof fetch = fetch,
): Promise<Result> {
  try {
    const response = await request(
      "https://api.firecrawl.dev/v2/team/credit-usage",
      {
        headers: { Authorization: `Bearer ${key}` },
        redirect: "error",
        signal: AbortSignal.timeout(15_000),
      },
    );
    if (!response.ok) {
      return {
        ok: false,
        status: response.status,
        error: "credit usage unavailable",
      };
    }
    const body = await response.json();
    const data = body?.data;
    if (body?.success !== true || !credits(data?.remainingCredits)) {
      return {
        ok: false,
        status: response.status,
        error: "no valid remainingCredits",
      };
    }
    const plan = data.planCredits ?? null;
    const end = data.billingPeriodEnd ?? null;
    if (
      (plan !== null && !credits(plan)) ||
      (end !== null &&
        (typeof end !== "string" || !Number.isFinite(Date.parse(end))))
    ) {
      return {
        ok: false,
        status: response.status,
        error: "invalid credit period",
      };
    }
    return {
      ok: true,
      row: {
        remaining_credits: data.remainingCredits,
        plan_credits: plan,
        billing_period_end: end,
      },
    };
  } catch {
    return { ok: false, status: 0, error: "credit usage read failed" };
  }
}
