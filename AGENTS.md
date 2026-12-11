# Client demo rules
1. Create every new client site inside `/home/ubuntu/client-demos/projects/<slug>/index.html` using Tailwind CSS CDN (Hero, Call/WhatsApp buttons, Services, Reviews, Google Maps link).
2. Always zip from INSIDE the project folder so `index.html` is at the ZIP root:
   `cd /home/ubuntu/client-demos/projects/<slug> && zip -r /home/ubuntu/client-demos/zips/<slug>.zip .`
3. When asked to edit an existing site, update `/home/ubuntu/client-demos/projects/<slug>/` and re-run the zip command from inside that folder to overwrite `/home/ubuntu/client-demos/zips/<slug>.zip`.
4. Keep project slugs lowercase-kebab-case. Put generated zips only in `/home/ubuntu/client-demos/zips/`.
