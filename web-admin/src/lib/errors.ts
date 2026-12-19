export function friendlyErrorMessage(err: unknown): string {
  const raw = err instanceof Error ? err.message : String(err ?? "");
  const lower = raw.toLowerCase();

  if (lower.includes("invalid login credentials")) {
    return "Incorrect email or password. Please check and try again.";
  }
  if (lower.includes("email not confirmed")) {
    return "Your account email is not confirmed yet.";
  }
  if (lower.includes("too many requests") || lower.includes("rate limit")) {
    return "Too many attempts. Please wait a minute and try again.";
  }
  if (lower.includes("failed to fetch") || lower.includes("networkerror")) {
    return "Unable to reach the server. Please check your internet connection.";
  }
  if (lower.includes("jwt expired")) {
    return "Your session expired. Please sign in again.";
  }
  if (lower.includes("row-level security") || lower.includes("permission denied")) {
    return "You do not have permission to perform this action.";
  }

  return raw || "Something went wrong. Please try again.";
}
