FROM odoo:18

# Copy our custom addon into the folder the official Odoo image already reads
COPY --chown=odoo:odoo addons/ /mnt/extra-addons/
