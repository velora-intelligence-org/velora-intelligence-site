import "jsr:@supabase/functions-js/edge-runtime.d.ts";

Deno.serve((_req: Request) => {
  return new Response(
    JSON.stringify({
      ok: false,
      error: "endpoint_disabled",
      message: "The legacy Shopify orders sync endpoint has been disabled pending an independent security and scope review."
    }),
    {
      status: 410,
      headers: {
        "Content-Type": "application/json",
        "Cache-Control": "no-store"
      }
    }
  );
});
