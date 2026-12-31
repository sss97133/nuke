/** What a robots.txt lets us read (RFC 9309): the rules for our name, or else for everyone; the longest that matches wins, a tie allows. */
export function robots(file: string, me = "deno"): { allows: (path: string) => boolean; delay_s: number } {
  const groups: { who: string[]; rules: { allow: boolean; path: string }[]; delay_s: number }[] = [];
  let naming = false;
  for (const line of file.split(/\r?\n/)) {
    const [, key = "", value = ""] = line.replace(/#.*/, "").match(/^\s*([a-z-]+)\s*:\s*(.*?)\s*$/i) ?? [];
    if (key.toLowerCase() === "user-agent") {
      if (!naming) groups.push({ who: [], rules: [], delay_s: 0 });
      groups.at(-1)!.who.push(value.toLowerCase());
      naming = true;
    } else if (key && groups.length) {
      naming = false;
      if (/^(dis)?allow$/i.test(key) && value) groups.at(-1)!.rules.push({ allow: /^allow$/i.test(key), path: value });
      if (/^crawl-delay$/i.test(key)) groups.at(-1)!.delay_s = Number(value) || 0;
    }
  }
  const named = groups.filter((g) => g.who.includes(me));
  const ours = named.length ? named : groups.filter((g) => g.who.includes("*"));
  const matches = (rule: string, path: string) =>
    new RegExp("^" + rule.replace(/\*+/g, "*").replace(/[.+?^{}()|[\]\\]|\$(?!$)/g, "\\$&").replaceAll("*", ".*")).test(path);
  return {
    delay_s: Math.max(0, ...ours.map((g) => g.delay_s)),
    allows: (path) => {
      const hits = ours.flatMap((g) => g.rules).filter((r) => matches(r.path, path));
      const longest = Math.max(0, ...hits.map((r) => r.path.length));
      return !hits.length || hits.some((r) => r.allow && r.path.length === longest);
    },
  };
}
