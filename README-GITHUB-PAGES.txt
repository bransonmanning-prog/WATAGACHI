WATAGACHI ERP — GitHub Pages update

Upload the extracted files to the repository root and keep the included folder layout, especially assets/ and supabase/.
The site expects app.html, index.html, customer.html, the JavaScript files, and assets/ to remain at these relative paths.

This package contains the website source and product/logo images. It does not contain or modify the live Supabase records. Keep the existing Supabase project and publishable key configuration in supabase-config.js.

The Supabase schema file is included for reference. Do not rerun SQL just to publish the website. If customer pickup RPCs are not installed in your project, first download a backup of the shared erp_state record, then review and run supabase/schema.sql in Supabase SQL Editor.
