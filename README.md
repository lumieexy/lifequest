<p align="center"><img src="brand/lifequesting-logo.png" alt="LifeQuesting" width="520"></p>

# LifeQuesting

Level up your real life. LifeQuesting turns fitness, money, study and everyday goals into an RPG: daily quests, boss battles for big goals, a customisable pixel hero, Singapore MRT and landmark collecting, step tracking, and friends with party quests and weekly duels.

- **Installable web app**: add it to your home screen on iPhone or Android, and it works offline.
- **No build step**: plain HTML, CSS and JavaScript in `index.html`.
- **AI quest coach**: describe what you want to work on and Google Gemini suggests daily quests you can add in one tap (signed-in players, 10 a day).
- **Optional accounts**: Supabase for sign-in, cloud save, friends, chat and feedback. See [SETUP-FRIENDS.md](SETUP-FRIENDS.md) and `supabase/schema.sql`.

Built by Lumi Lee · [github.com/lumieexy](https://github.com/lumieexy)

Live at **[lifequesting.netlify.app](https://lifequesting.netlify.app)**.

## Automatic updates from GitHub (set up once)

GitHub is the one place to update LifeQuesting. Netlify republishes the website by itself, and new database changes go to Supabase by themselves. LifeQuesting uses its **own** Supabase project, separate from BowCount.

**Netlify (website):** in Netlify open **lifequesting**, go to **Site configuration → Build & deploy → Continuous deployment → Link repository**, choose **GitHub**, then pick **lumieexy/lifequest** and branch **main**. Leave the build command empty and the publish directory as `.`. `netlify.toml` already holds these settings. Every push to `main` updates lifequesting.netlify.app within about a minute.

**Supabase (database):** the workflow in `.github/workflows/supabase.yml` applies new files in `supabase/migrations/` to the LifeQuesting database.
1. In the LifeQuesting Supabase project, click **Connect** at the top and copy the **Session pooler** connection string (it starts with `postgresql://postgres.rzlujehwuwafnymfowjt`). You can leave `[YOUR-PASSWORD]` in it.
2. In GitHub, open this repo, then go to **Settings → Secrets and variables → Actions → New repository secret**. Add `SUPABASE_DB_URL` with that connection string, and `SUPABASE_DB_PASSWORD` with your database password. The workflow puts the password in for you and handles special characters.
3. Open the **Actions** tab, choose **Update LifeQuesting database and functions**, and click **Run workflow** once to check it works.

To change the database later, add a new file in `supabase/migrations/` named like `20270115093000_add_pets.sql`. Never edit old migration files.

**App settings:** `config.js` holds the Supabase Project URL and the publishable key. The publishable key is safe in a website. Never put the service_role or secret key in this repo.

## Make the emails say LifeQuesting

In Supabase, go to **Authentication → Emails → Templates**. For each template, set the subject and paste in the matching file from `supabase/emails/`:

| Template | Subject | File |
|---|---|---|
| Confirm signup | Confirm your LifeQuesting account | `confirm-signup.html` |
| Reset password | Reset your LifeQuesting password | `reset-password.html` |
| Change email address | Confirm your new LifeQuesting email | `change-email.html` |

Then go to **Authentication → URL Configuration**. Set **Site URL** to `https://lifequesting.netlify.app` and add `https://lifequesting.netlify.app/**` under **Redirect URLs**, so the email buttons open the app.

## AI quest coach (set up once)

The coach runs as a Supabase Edge Function in `supabase/functions/quest-coach/` and calls Google Gemini. The API key stays on Supabase and is never in the website.

1. Get a free Gemini API key at [aistudio.google.com/apikey](https://aistudio.google.com/apikey).
2. In Supabase, open **Edge Functions → Secrets** and add `GEMINI_API_KEY` with that key. (Optional: `GEMINI_MODEL` to choose another model; the default is `gemini-flash-latest`.)
3. Create a Supabase access token at [supabase.com/dashboard/account/tokens](https://supabase.com/dashboard/account/tokens), then add it in GitHub as the secret `SUPABASE_ACCESS_TOKEN`.
4. Push to `main` or run the workflow. It applies `use_ai_credit` (the 10-a-day limit) and deploys the function.
