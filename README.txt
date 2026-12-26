RECIPE SCREEN FOR THE KINDLE

Share a recipe page to one mail address, and it appears on the Kindle by itself, marked New.

SENDING A RECIPE (family)
On the recipe page, tap Share, pick the mail app, choose the recipe contact, and press Send.
A recipe typed into the mail works too: put the word Ingredients on its own line, then Directions.
A photo of a printed or handwritten recipe works too, once photo reading is set up (below).
Put all the pages of one recipe in one mail, and only one recipe in a mail.

COOKING
Wake the Kindle and tap a recipe. The first time, press Keep or Remove.
The first mail from a new address asks once whether to accept recipes from it.

SETUP, ONCE (after the Kindle is opened up and KOReader 2026.07 or newer runs)
1. Make a Gmail account that is only for recipes, and turn on 2-Step Verification.
2. Make an app password at https://myaccount.google.com/apppasswords
3. Fill in recipe-mail.txt with the address and the app password.
4. Connect the Kindle by USB. Copy recipescreen.koplugin to koreader/plugins,
   and recipe-mail.txt to the koreader folder. Then empty the copy on the computer.
5. Join the WiFi on the Kindle and start KOReader. Open Tools, More tools, Recipes.
6. In the menu at the top left, open Settings. Tap Test the connection, then Open at start.
7. Save the address as a contact on the family's phones.

PHOTOS, OPTIONAL
Photos go to Google's Gemini, which sends back the text. Nothing is sent without a key.
1. Read Google's terms first: https://aistudio.google.com/docs/terms
   They say adults only, and not for an app that people under 18 are likely to use.
   On a free key, Google may use the photos to improve its products, and people may look at them.
2. Signed in as the recipe account, make a key in Google AI Studio (https://aistudio.google.com/docs/api-key).
   Leave billing off, so it can't cost anything.
3. Save it by itself in a text file named gemini-key.txt, and copy that to the koreader folder.
4. On the Kindle, tap Settings, then Test the connection.
The photo stays on the Kindle with the recipe. Tap Show the photo, and compare every amount before you press Keep.
[?] marks what Gemini couldn't read. A line with [?] is never scaled or converted.
When the free limit is used up, the recipe waits in the list as "Photo, not read yet", and the next check tries again.
Gemini refuses to copy some published pages. Then copy the text with Google Lens or Live Text, and paste it into a mail.
iPhone photos in the HEIC format can be read, but the Kindle can't show them. Mail usually sends JPEG instead.
Up to 6 photos and about 13 MB fit in one mail.

TAGS
Open a recipe and tap Labels to add a tag or a category. "Rename a tag or category" in the menu changes it on every recipe.

HOW IT CHECKS
It looks for mail when the recipe list opens and when the Kindle wakes, at most every 5 minutes.
It turns WiFi on for that, and off again. The list opens at once and never waits.
"Check for new recipes" in the menu does it right away.

THE APP PASSWORD
It is stored as plain text on the Kindle. Whoever has it can get into that Google account,
so use the account for nothing else. If the Kindle goes missing, remove the app password at Google.
The add-on only reads the inbox. It never sends, changes or deletes mail.

IF SOMETHING DOESN'T ARRIVE
- Look in the account's Spam folder. The Kindle reads the inbox only.
- Mail whose sender Gmail couldn't confirm is ignored without a word.
- "Couldn't read this one" shows the link and the reason. Paste the recipe's text into a mail instead.
- Check the date on the Kindle. A wrong date looks like a bad certificate.

IN SETTINGS, IF YOU WANT IT
- Who can send: change your answer about an address.
- Back up: writes koreader/recipes-backup.json, to copy to a computer over USB. Restore reads it back.
  Photos are not in it. They are in koreader/recipe-photos, and still in the mailbox.
- Receive from a phone on this WiFi: shows a code to scan, with no mail needed.
- Add from USB: reads recipe pages saved as .html in koreader/recipes.
- Import from Notion: copies links tagged Food. Needs a read-only key in koreader/notion-key.txt.

ALSO WORTH SETTING IN KOREADER
Screen, Sleep screen, Wallpaper: leave the screen as it is, so the recipe stays visible.

TESTS
tests/run.sh checks the recipe rules, and runs the add-on with stand-ins for KOReader's screens,
Gmail, Gemini, a recipe site and Notion. The real Kindle, Gmail and Gemini still have to confirm it.
Opening at start and keeping the reader awake follow the approach of Lardo
(github.com/ArturZurawski/lardo.koplugin, MIT license, copyright 2026 az).
