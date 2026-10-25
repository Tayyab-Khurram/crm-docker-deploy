import json

from odoo import http
from odoo.http import request


class LicenseApi(http.Controller):

    @http.route("/api/health", type="http", auth="none", methods=["GET"], csrf=False)
    def health(self, **kwargs):
        """Public health check. Works even before a database exists."""
        return request.make_json_response({"status": "ok"})

    @http.route(
        "/api/license/check",
        type="http",
        auth="public",
        methods=["POST"],
        csrf=False,
    )
    def check_license(self, **kwargs):
        """Body: {"key": "ABC-123"}  ->  {"valid": true/false, "status": "..."}"""
        try:
            payload = json.loads(request.httprequest.data or b"{}")
        except ValueError:
            return request.make_json_response({"error": "Body must be valid JSON"}, status=400)

        key = payload.get("key") if isinstance(payload, dict) else None
        key = (key or "").strip()
        if not key:
            return request.make_json_response({"error": "Missing 'key'"}, status=400)

        result = request.env["license.key"].sudo().check_key(key)
        return request.make_json_response(result)
