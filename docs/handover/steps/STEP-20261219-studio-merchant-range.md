# Merchant Studio binary range review

The Android prototype can fetch a selected owned clip through
`GET /v1/merchant/storefront/videos/{id}` with the existing Bearer header.
No session information is in the URL. Optional single byte Range gets
206 (or 416); without Range the response is 200. Cache-Control is private,
no-store. Workspace delegation is deliberately excluded in this first review.
No financial logic, public visibility or existing media endpoint was changed.

Service selects only one owned video from the current store. Identity validates
the session with the same read limiter, forwards the range to the private API,
and checks MIME/size before relaying with backpressure and without buffering
the whole MP4. The individual selected clip is still decoded from database
base64 on the private server; this patch is not object storage or transcoding.
Slow clients have a 120-second request ceiling; header acquisition has an
8-second ceiling.

Validation: synthetic HTTP tests in server/test/merchant_studio_video.test.mjs
and server/test/studio_single_video.test.mjs passed (3 tests). Client observed
the first upstream chunk before allowing the second. No real customer media,
Samsung, Caddy runtime, database integration, CDN, or new deployment tested.
Base is QA 05ca807, not the laptop baseline. Review affected paths first;
do not replace laptop files or test-server routes blindly.
