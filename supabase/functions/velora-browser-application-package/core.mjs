export function extractApplicationMessage(value) {
  const source = String(value ?? "").replace(/\r\n?/g, "\n").trim();
  if (!source) return "";

  const heading = /^#{1,3}\s+Short application message\s*$/im;
  const match = heading.exec(source);
  if (match) {
    const start = match.index + match[0].length;
    const remaining = source.slice(start);
    const nextHeading = remaining.search(/^#{1,3}\s+/m);
    const section = (nextHeading >= 0 ? remaining.slice(0, nextHeading) : remaining).trim();
    if (!section || /\$cover\d*\$/i.test(section)) return "";
    return section.slice(0, 12000);
  }

  // Structured packs contain internal notes, samples and checklist text.
  // Never send the whole pack as a free-text answer when no explicit
  // application-message section exists.
  if (/\$cover\d*\$/i.test(source) || /^#{1,3}\s+/m.test(source)) return "";
  return source.slice(0, 12000);
}

export function resolveVerifiedSubmissionTarget(routeVerified, verifiedUrl) {
  if (routeVerified !== true || typeof verifiedUrl !== "string" || !verifiedUrl.trim()) return null;
  try {
    const target = new URL(verifiedUrl.trim());
    if (target.protocol !== "https:" || !target.hostname || target.username || target.password) return null;
    return target;
  } catch {
    return null;
  }
}
