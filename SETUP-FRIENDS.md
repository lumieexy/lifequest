# Turning on LifeQuesting accounts, cloud saves, friends and feedback

1. Go to supabase.com and create a **new project** (Region: Singapore). Save the database password somewhere safe.
2. Open **SQL Editor**, paste everything from `supabase/schema.sql`, and click **Run**. It is safe to run again later.
3. Open **Project Settings > API** (or **Data API**) and copy:
   - the **Project URL** (looks like `https://abcd1234.supabase.co`)
   - the **publishable / anon key** (safe to put in a website; never use the `service_role` / secret key)
4. Open `config.js` (on GitHub: tap the file, then the pencil ✏️ to edit) and paste them between the quotes:
   `supabaseUrl: 'https://abcd1234.supabase.co',`
   `supabaseKey: 'sb_publishable_…',`
   Commit the change. Netlify publishes it automatically within a minute.
5. In Supabase, go to **Authentication > URL Configuration** and set **Site URL** to your Netlify address (and add it under Redirect URLs), so sign-up confirmation and password-reset emails link back to the app.
6. Open your Netlify address and create your own account.
7. Make yourself an admin: in SQL Editor run (with your email)
   `insert into public.admins (user_id) select id from auth.users where email = 'you@example.com';`
   Then reload the app: **Account > Admin dashboard** shows players, sign-ups, feedback, ratings and reports.

To remove a player, delete them under Authentication > Users.
