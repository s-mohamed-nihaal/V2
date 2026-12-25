import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

const json = (data: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: cors });

async function hmacSha256Hex(secret: string, message: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, enc.encode(message));
  return Array.from(new Uint8Array(signature))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: cors });
  }

  if (req.method !== "POST") {
    return json({ verified: false, error: "Method not allowed" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

    if (!supabaseUrl || !supabaseServiceKey) {
      return json({ verified: false, error: "Server configuration missing" }, 500);
    }

    const admin = createClient(supabaseUrl, supabaseServiceKey);

    // Verify user authentication via Supabase JWT
    const authHeader = req.headers.get("Authorization") ?? "";
    const token = authHeader.replace(/^Bearer\s+/i, "").trim();

    if (!token) {
      return json({ verified: false, error: "Unauthorized" }, 401);
    }

    const { data: authData, error: authError } = await admin.auth.getUser(token);
    const user = authData?.user;

    if (authError || !user) {
      return json({ verified: false, error: "Unauthorized" }, 401);
    }

    const keyId = Deno.env.get("RAZORPAY_KEY_ID");
    const keySecret = Deno.env.get("RAZORPAY_KEY_SECRET");

    if (!keyId || !keySecret) {
      return json({ verified: false, error: "Payment service not configured" }, 500);
    }

    const rzpAuth = `Basic ${btoa(`${keyId}:${keySecret}`)}`;
    const body = await req.json();
    const { paymentId, orderId, signature, type, itemId, recover } = body;

    let orders: any[] = [];
    let targetPaymentId: string | null = null;

    if (recover === true) {
      // Recovery check: Look for recent unsettled orders created by this user for the item
      const { data: recoveredOrders } = await admin
        .from("payment_orders")
        .select("*")
        .eq("user_id", user.id)
        .eq("item_type", type)
        .eq("item_id", itemId)          // filter on item_id (the column actually written)
        .gte("created_at", new Date(Date.now() - 24 * 3600 * 1000).toISOString())
        .order("created_at", { ascending: false })
        .limit(5);

      // Production status CHECK allows PENDING / SUCCESS / FAILED / EXPIRED.
      // Only orders still PENDING are eligible for recovery.
      orders = (recoveredOrders ?? []).filter(
        (o: any) => String(o.status ?? "").toUpperCase() === "PENDING",
      );
    } else {
      if (!paymentId || !orderId || !signature) {
        return json({ verified: false, error: "Incomplete payment details" }, 400);
      }

      // Confirm order ownership: order must exist and belong to the authenticated user
      const { data: matchedOrders, error: orderLookupErr } = await admin
        .from("payment_orders")
        .select("*")
        .eq("order_id", orderId)
        .eq("user_id", user.id)
        .limit(1);

      if (orderLookupErr || !matchedOrders || matchedOrders.length === 0) {
        return json(
          { verified: false, error: "Order not found or unauthorized for this user" },
          404,
        );
      }

      // Cryptographic HMAC-SHA256 signature verification
      const expectedSignature = await hmacSha256Hex(keySecret, `${orderId}|${paymentId}`);
      if (!timingSafeEqual(expectedSignature, signature)) {
        return json({ verified: false, error: "Invalid payment signature" }, 400);
      }

      orders = matchedOrders;
      targetPaymentId = paymentId;
    }

    for (const order of orders) {
      // Validate payment status directly against Razorpay API (source of truth)
      let payRecord: any = null;

      // Production stores the expected amount in amount_paise (bigint)
      const orderAmountPaise = Number(order.amount_paise);
      if (!Number.isSafeInteger(orderAmountPaise) || orderAmountPaise <= 0) {
        continue;
      }
      // Course/bundle id is stored in course_id (text); item_id is a legacy fallback
      const courseKey: string = String(order.course_id ?? order.item_id ?? "");
      if (!courseKey) continue;

      if (String(order.status ?? "").toUpperCase() !== "SUCCESS") {
        const rzpResponse = await fetch(
          `https://api.razorpay.com/v1/orders/${order.order_id}/payments`,
          { headers: { Authorization: rzpAuth } },
        );

        if (!rzpResponse.ok) {
          continue;
        }

        const rzpJson = await rzpResponse.json();
        const paymentsList: any[] = rzpJson.items ?? [];

        payRecord = paymentsList.find(
          (p: any) =>
            p.status === "captured" &&
            p.amount === orderAmountPaise &&
            p.currency === "INR" &&     // payment_orders has no currency column; INR is the only supported currency
            (!targetPaymentId || p.id === targetPaymentId),
        );

        if (!payRecord) {
          continue;
        }
      }

      const confirmedPayId = payRecord?.id ?? order.payment_id ?? targetPaymentId;
      if (!confirmedPayId) continue;

      // Determine course or bundle details
      let resolvedCourseId: string | null = null;
      let resolvedCourseName = "";

      // 1. Try finding by course_id (saved at order creation), falling back to item_id
      const isUuid = (str: string) =>
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(str);

      let courseById: any = null;
      if (isUuid(courseKey)) {
        const { data } = await admin
          .from("courses")
          .select("id,title,subject,subject_id")
          .eq("id", courseKey)
          .maybeSingle();
        courseById = data;
      }

      if (courseById) {
        resolvedCourseId = courseById.id;
        if (order.item_type === "bundle") {
          // Normalize bundle title to include Combo/Package keyword for app unlock logic
          resolvedCourseName = courseById.title;
        } else {
          resolvedCourseName = courseById.subject || courseById.title;
        }
      } else {
        // Fallback: If item_id is a subject name, title, or subject_id slug
        const { data: courseBySubject } = await admin
          .from("courses")
          .select("id,title,subject,subject_id")
          .or(`subject.eq."${courseKey}",title.eq."${courseKey}",subject_id.eq."${courseKey}"`)
          .limit(1)
          .maybeSingle();

        if (courseBySubject) {
          resolvedCourseId = courseBySubject.id;
          if (order.item_type === "bundle") {
            resolvedCourseName = courseBySubject.title;
          } else {
            resolvedCourseName = courseBySubject.subject || courseBySubject.title;
          }
        } else {
          // Fallback if not in courses table
          resolvedCourseName = order.course_title || courseKey;
        }
      }

      // Ensure bundle course_name contains combo/package keyword so fetchUnlockedSubjectNames unlocks the entire year
      if (order.item_type === "bundle") {
        const lower = resolvedCourseName.toLowerCase();
        if (!lower.includes("combo") && !lower.includes("package")) {
          if (lower.includes("first") || lower.includes("year 1")) {
            resolvedCourseName = "First Year Combo Package";
          } else if (lower.includes("second") || lower.includes("year 2")) {
            resolvedCourseName = "Second Year Combo Package";
          } else if (lower.includes("final") || lower.includes("year 3") || lower.includes("year 4")) {
            resolvedCourseName = "Final Year Combo Package";
          } else {
            resolvedCourseName = `${resolvedCourseName} Combo Package`;
          }
        }
      }

      // Check for duplicate purchase using payment_id to prevent duplicate rows per payment
      const { data: existingPurchases } = await admin
        .from("purchases")
        .select("id")
        .eq("payment_id", confirmedPayId)
        .limit(1);

      if (!existingPurchases || existingPurchases.length === 0) {
        const now = new Date();
        const expiry = new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000).toISOString();
        const purchaseRow: Record<string, unknown> = {
          user_id: user.id,
          course_name: resolvedCourseName,
          payment_id: confirmedPayId,
          amount: Math.round(orderAmountPaise / 100),
          status: "active",
          purchased_at: now.toISOString(),
          valid_until: expiry,
          expires_at: expiry,
        };

        if (resolvedCourseId) {
          purchaseRow.course_id = resolvedCourseId;
        }

        // Check if an existing row exists for THIS user and THIS specific course/bundle to renew/update
        // without touching unrelated courses or other users' records
        let existingUserRowQuery = admin
          .from("purchases")
          .select("id,course_id,course_name")
          .eq("user_id", user.id);

        if (resolvedCourseId) {
          existingUserRowQuery = existingUserRowQuery.eq("course_id", resolvedCourseId);
        } else {
          existingUserRowQuery = existingUserRowQuery.eq("course_name", resolvedCourseName);
        }

        const { data: existingRows } = await existingUserRowQuery;
        const matchingExisting = existingRows?.find(
          (r: any) =>
            (resolvedCourseId && r.course_id === resolvedCourseId) ||
            r.course_name === resolvedCourseName,
        );

        const { error: upsertErr } = matchingExisting
          ? await admin.from("purchases").update(purchaseRow).eq("id", matchingExisting.id)
          : await admin.from("purchases").insert(purchaseRow);

        if (upsertErr && upsertErr.code !== "23505") {
          console.error("purchases save error:", upsertErr.message);
          throw new Error(upsertErr.message);
        }
      }

      // Mark order as successful in payment_orders (status CHECK: PENDING/SUCCESS/FAILED/EXPIRED)
      // Purchase is already granted above; a failure here is logged, not fatal.
      const { error: orderUpdateErr } = await admin
        .from("payment_orders")
        .update({ status: "SUCCESS", payment_id: confirmedPayId })
        .eq("order_id", order.order_id);
      if (orderUpdateErr) {
        console.error("payment_orders status update failed:", orderUpdateErr.message);
      }

      return json({
        verified: true,
        paymentId: confirmedPayId,
        orderId: order.order_id,
        courseName: resolvedCourseName,
      });
    }

    // Never grant access to an unverified or pending payment
    return json({
      verified: false,
      pending: recover !== true,
      error: recover === true ? "No settled payment to recover" : "Payment confirmation is pending with gateway",
    });
  } catch (err: any) {
    console.error("verify error:", err?.message || err);
    return json({ verified: false, error: err?.message || "Verification failed" }, 500);
  }
});