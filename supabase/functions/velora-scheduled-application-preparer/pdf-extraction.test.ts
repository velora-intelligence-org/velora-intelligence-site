import { assertEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert@1";
import { extractCvText } from "./pdf-extraction.ts";
import { shouldUseGeminiCvFallback } from "./provider-routing.ts";

function makePdf(pageTexts: string[]): Uint8Array {
  const objects: string[] = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [" + pageTexts.map((_,i)=> (4+i*2)+" 0 R").join(" ") + "] /Count " + pageTexts.length + " >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
  ];
  pageTexts.forEach((text,i)=>{
    const page=4+i*2, content=page+1;
    const stream=text ? "BT /F1 12 Tf 50 750 Td ("+text.replace(/[()\\]/g," ")+") Tj ET" : "";
    objects.push("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents "+content+" 0 R >>");
    objects.push("<< /Length "+stream.length+" >>\nstream\n"+stream+"\nendstream");
  });
  let pdf="%PDF-1.4\n"; const offsets=[0];
  objects.forEach((o,i)=>{offsets.push(pdf.length);pdf+=(i+1)+" 0 obj\n"+o+"\nendobj\n";});
  const xref=pdf.length;
  pdf+="xref\n0 "+(objects.length+1)+"\n0000000000 65535 f \n";
  offsets.slice(1).forEach(o=>pdf+=String(o).padStart(10,"0")+" 00000 n \n");
  pdf+="trailer\n<< /Size "+(objects.length+1)+" /Root 1 0 R >>\nstartxref\n"+xref+"\n%%EOF";
  return new TextEncoder().encode(pdf);
}

Deno.test("extracts selectable text from a real PDF fixture",async()=>{
  const response=await fetch("https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf");
  if(!response.ok) throw new Error("Pinned PDF fixture fetch failed: HTTP "+response.status);
  const result=await extractCvText(await response.blob(),1);
  assertEquals(result.pages,1);
  assertStringIncludes(result.text.toLowerCase(),"dummy");
});
Deno.test("rejects malformed PDF bytes",async()=>{await assertRejects(()=>extractCvText(new Blob(["not a PDF"])));});
Deno.test("rejects scanned or image-only PDFs",async()=>{await assertRejects(()=>extractCvText(new Blob([makePdf([""])])),Error,"OCR/manual review");});
Deno.test("rejects PDFs over 20 pages",async()=>{await assertRejects(()=>extractCvText(new Blob([makePdf(Array.from({length:21},()=>"Page content"))])),Error,"20-page");});
Deno.test("rejects oversized CVs before parsing",async()=>{await assertRejects(()=>extractCvText(new Blob([new Uint8Array(8*1024*1024+1)])),Error,"8 MB");});

Deno.test("Gemini CV fallback requires explicit opt-in", () => {
  assertEquals(shouldUseGeminiCvFallback(undefined), false);
  assertEquals(shouldUseGeminiCvFallback("false"), false);
  assertEquals(shouldUseGeminiCvFallback("TRUE"), false);
  assertEquals(shouldUseGeminiCvFallback("true"), true);
});
