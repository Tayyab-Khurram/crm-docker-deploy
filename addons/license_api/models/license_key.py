from odoo import api, fields, models


class LicenseKey(models.Model):
    _name = "license.key"
    _description = "License key"

    name = fields.Char(string="License key", required=True, index=True)
    customer = fields.Char(string="Customer")
    expiry_date = fields.Date(string="Expiry date")
    active = fields.Boolean(string="Active", default=True)

    _sql_constraints = [
        ("name_unique", "unique(name)", "This license key already exists."),
    ]

    @api.model
    def check_key(self, key):
        """Return a small dict describing the state of a license key."""
        record = (
            self.sudo()
            .with_context(active_test=False)
            .search([("name", "=", key)], limit=1)
        )
        if not record:
            return {"valid": False, "status": "unknown"}
        if not record.active:
            return {"valid": False, "status": "revoked"}
        if record.expiry_date and record.expiry_date < fields.Date.today():
            return {
                "valid": False,
                "status": "expired",
                "expiry_date": str(record.expiry_date),
            }
        return {
            "valid": True,
            "status": "valid",
            "expiry_date": str(record.expiry_date) if record.expiry_date else None,
        }
