/** Manual evidence must never be promoted to a trusted receipt. */
export function manualReceiptStatus(): "reported" {
  return "reported";
}
