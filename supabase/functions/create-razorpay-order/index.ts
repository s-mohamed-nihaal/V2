import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

function jsonResponse(
  data: Record<string, unknown>,
  status = 200,
) {
  return new Response(JSON.stringify(data), {
    status,
    headers: corsHeaders,
  });
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

    if (!supabaseUrl || !supabaseServiceKey) {
      return jsonResponse({ error: "Supabase environment configuration is missing" }, 500);
    }

    const admin = createClient(supabaseUrl, supabaseServiceKey);

    // Authenticate caller using the Supabase Authorization token
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();

    if (!token) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }

    const { data: authData, error: authError } = await admin.auth.getUser(token);
    const user = authData?.user;

    if (authError || !user) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }

    const body = await req.json();
    const { currency, receipt, type, itemId, bundleTitle } = body;

    // Validate type.
    if (typeof type !== "string" || !["subject", "bundle"].includes(type)) {
      return jsonResponse({ error: "Invalid purchase type" }, 400);
    }

    // itemId must be a non-empty string for subjects.
    // For bundles, itemId may be empty when the UI used the orElse fallback
    // (Course with id:''); bundleTitle is used for title-based lookup instead.
    const itemIdStr = typeof itemId === "string" ? itemId.trim() : "";
    const bundleTitleStr = typeof bundleTitle === "string" ? bundleTitle.trim() : "";

    if (type === "subject" && itemIdStr.length === 0) {
      return jsonResponse({ error: "Invalid purchase details: itemId is required for subjects" }, 400);
    }
    if (type === "bundle" && itemIdStr.length === 0 && bundleTitleStr.length === 0) {
      return jsonResponse({ error: "Invalid purchase details: bundleId or bundleTitle required" }, 400);
    }

    if (currency != null && currency !== "INR") {
      return jsonResponse({ error: "Unsupported currency" }, 400);
    }

    // ---------------------------------------------------------------
    // Fetch the canonical course record from the database.
    // For both subjects and bundles:
    // 1. If itemId is a valid UUID, look up by courses.id.
    // 2. Otherwise look up by subject_id, title, or subject.
    // 3. For bundles, fall back to title-based search (exact/ilike).
    // ---------------------------------------------------------------
    const isUuid = (str: string) =>
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(str);

    let courseRow: { id: string; title: string; subject: string | null; price: number } | null = null;

    if (itemIdStr.length > 0 && isUuid(itemIdStr)) {
      const { data, error: err } = await admin
        .from("courses")
        .select("id, title, subject, price")
        .eq("id", itemIdStr)
        .maybeSingle();

      if (err) {
        console.error("courses UUID lookup error:", err.message);
        return jsonResponse({ error: "Unable to look up course details" }, 500);
      }
      courseRow = data;
    }

    // If itemId is a slug (e.g. package_first_year) or title, look up by subject_id/title
    if (!courseRow && itemIdStr.length > 0) {
      const { data, error: err } = await admin
        .from("courses")
        .select("id, title, subject, price")
        .or(`subject_id.eq."${itemIdStr}",title.eq."${itemIdStr}",subject.eq."${itemIdStr}"`)
        .limit(1)
        .maybeSingle();

      if (err) {
        console.warn("courses non-UUID lookup warning:", err.message);
      } else if (data) {
        courseRow = data;
      }
    }

    // Bundle title-based fallback: used when itemId was empty or non-matching.
    if (!courseRow && type === "bundle" && bundleTitleStr.length > 0) {
      console.log("Bundle UUID lookup missed; trying title fallback:", bundleTitleStr);
      const { data, error: err } = await admin
        .from("courses")
        .select("id, title, subject, price")
        .ilike("title", bundleTitleStr)   // case-insensitive exact match
        .maybeSingle();

      if (err) {
        console.error("bundle title lookup error:", err.message);
        return jsonResponse({ error: "Unable to look up bundle details" }, 500);
      }
      courseRow = data;
    }

    if (!courseRow) {
      const detail = type === "bundle"
        ? `bundle '${bundleTitleStr || itemIdStr}' not found in courses table`
        : `course '${itemIdStr}' not found`;
      console.error("Course lookup failed:", detail);
      return jsonResponse({ error: "Course not found" }, 404);
    }

    // For subjects, prefer the subject name; for bundles, use the bundle title.
    const courseTitle: string =
      type === "subject"
        ? (courseRow.subject || courseRow.title)
        : courseRow.title;

    // Server-authoritative amount in paise. DB stores price in rupees.
    const priceRupees = Number(courseRow.price);
    if (!Number.isFinite(priceRupees) || priceRupees <= 0) {
      console.error("Course has invalid price:", courseRow.price);
      return jsonResponse({ error: "Course price is not configured" }, 500);
    }
    const amountPaise = Math.round(priceRupees * 100);
    // ---------------------------------------------------------------

    const keyId = Deno.env.get("RAZORPAY_KEY_ID");
    const keySecret = Deno.env.get("RAZORPAY_KEY_SECRET");

    if (!keyId || !keySecret) {
      console.error("Razorpay credentials are missing.");
      return jsonResponse({ error: "Payment service is not configured" }, 500);
    }

    const orderPayload = {
      amount: amountPaise, // in paise — always server-determined
      currency: "INR",
      receipt:
        typeof receipt === "string" && receipt.length > 0
          ? receipt
          : `${type}_${itemId}_${Date.now()}`,
      notes: {
        type,
        itemId,
        userId: user.id,
      },
    };

    const credentials = btoa(`${keyId}:${keySecret}`);

    const orderResponse = await fetch("https://api.razorpay.com/v1/orders", {
      method: "POST",
      headers: {
        Authorization: `Basic ${credentials}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(orderPayload),
    });

    const order = await orderResponse.json();

    if (!orderResponse.ok) {
      console.error(
        "Razorpay order creation failed:",
        order.error?.code ?? "UNKNOWN_ERROR",
        order.error?.description ?? "",
      );
      return jsonResponse({ error: "Failed to create Razorpay order" }, 502);
    }

    // ---------------------------------------------------------------
    // FIX: Insert with the columns required by the production schema.
    //   - course_id    TEXT NOT NULL  → canonical DB id (from courses table)
    //   - course_title TEXT NOT NULL  → human-readable title (from courses table)
    //   - amount_paise BIGINT NOT NULL → server-determined paise
    //   - status       → PENDING (valid CHECK: PENDING/SUCCESS/FAILED/EXPIRED)
    //
    // Legacy columns (item_type, item_id) retained for verify-function fallback.
    // ---------------------------------------------------------------
    const { error: saveError } = await admin.from("payment_orders").insert({
      order_id: order.id,
      user_id: user.id,
      course_id: courseRow.id,            // NOT NULL — from DB, not client
      course_title: courseTitle,          // NOT NULL — from DB
      amount_paise: amountPaise,          // NOT NULL — server-determined
      item_type: type,                    // legacy — preserved for verify fallback
      item_id: itemIdStr || courseRow.id, // legacy — fallback to resolved id when client sent empty
      status: "PENDING",                  // CHECK: PENDING/SUCCESS/FAILED/EXPIRED
    });

    if (saveError) {
      console.error("payment_orders insert failed:", saveError.message);
      return jsonResponse({ error: "Unable to save payment order" }, 500);
    }

    return jsonResponse({
      id: order.id,
      amount: order.amount,
      currency: order.currency,
      receipt: order.receipt,
    });
  } catch (error) {
    console.error(
      "Order creation error:",
      error instanceof Error ? error.message : "Unknown error",
    );
    return jsonResponse({ error: "Unable to create payment order" }, 500);
  }
});
