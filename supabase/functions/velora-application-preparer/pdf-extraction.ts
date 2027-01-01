import { extractText, getDocumentProxy } from "npm:unpdf@3.1.0";

export async function extractCvText(blob: Blob, minimumTextLength = 250): Promise<{ text: string; pages: number }> {
  if (blob.size > 8 * 1024 * 1024) throw new Error("CV exceeds 8 MB.");
  const pdf = await getDocumentProxy(new Uint8Array(await blob.arrayBuffer()));
  try {
    if (pdf.numPages > 20) throw new Error("CV exceeds the 20-page extraction limit.");
    const extracted = await extractText(pdf, { mergePages: true });
    const text = String(extracted.text || "").replace(/\u0000/g, "").trim();
    if (text.length < minimumTextLength) throw new Error("PDF contains too little selectable text; OCR/manual review is required. No draft was generated.");
    return { text: text.slice(0, 30000), pages: extracted.totalPages };
  } finally { await pdf.loadingTask?.destroy?.(); }
}