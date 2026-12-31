RECIPE SCREEN FOR THE KINDLE

Share a recipe page to one mail address, and it appears on the Kindle by itself, marked New.

SENDING A RECIPE (family)
On the recipe page, tap Share, pick the mail app, choose the recipe contact, and press Send.
A recipe typed into the mail works too: put the word Ingredients on its own line, then Directions.
A photo of a printed or handwritten recipe works too, once photo reading is set up (below).
Put all the pages of one recipe in one mail, and only one recipe in a mail.

COOKING
Wake the Kindle and tap a recipe. The first time, press Keep or Remove.
Tap the line under the name to change the amounts, or to switch to metric or grams.
The star makes it a favorite. The icon beside it shows the recipe the way cookingforengineers.com does, with the screen turned:
ingredients on the left, and each step a box to the right that spans what it works on.
The boxes are worked out from the words of the steps, so they can be wrong. The table has the whole screen: tap the top of it for
the name, the icons and the menu, and tap the table to hide them. Tap the icon again to go back to the text.
The menu at the top right has labels, renaming, editing, brightness and removing. For a table it can also turn the screen the other way.
A page with no recipe data, like a blog post, is read from its text. Check such a recipe against the page.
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

FINDING A RECIPE
Tap the magnifying glass to search names, ingredients and labels.
"Show only" in the menu takes several tags and categories at once. It shows recipes that have every chosen tag
and one of the chosen categories.

LABELS
Open a recipe, and tap Labels in its menu to give it tags or a category.
"Labels" in the menu shows them all. Pick one to choose its recipes from one list, to rename it, or to delete it.

UPDATES
"Check for updates" in the menu gets the newest version from the main branch of
https://github.com/mcarlssen/kindle-recipes and asks to restart KOReader. The repository has to be public.
There is no version number to raise: whatever is on main is the newest version.
Once a day, a check for new mail also looks for an update. It only adds a line to the list, and installs nothing.
A download that is damaged or doesn't start is thrown away. Recipes and settings are kept outside the add-on, so they stay.
The version before it stays in koreader/recipescreen-previous. Settings has a button to go back to it.
If Recipes is missing after an update, copy that folder over USB to koreader/plugins/recipescreen.koplugin.

HOW IT CHECKS
It looks for mail when the recipe list opens and each time the Kindle wakes: WiFi goes on, the mail is read, and WiFi goes off.
Updates and links also turn WiFi on by themselves, and off again. The list opens at once and never waits.
The WiFi icon at the top right is black when connected, and gray when not. Tap it to turn WiFi on yourself.
It then stays on until you tap it again, or until the Kindle sleeps.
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

THE SLEEP PICTURE
It is cut from https://images.unsplash.com/vector-1761568686318-6c066a002be1 (Unsplash License).
"Sleep picture" in Settings turns it off, and brings back what KOReader showed before.
To use another one, replace koreader/recipe-sleep.png with a picture of 1072 by 1448.

TESTS
tests/run.sh checks the recipe rules, and runs the add-on with stand-ins for KOReader's screens,
Gmail, Gemini, GitHub, a recipe site and Notion. The real Kindle, Gmail and Gemini still have to confirm it.
Opening at start and keeping the reader awake follow the approach of Lardo
(github.com/ArturZurawski/lardo.koplugin, MIT license, copyright 2026 az).
