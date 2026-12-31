# Recipe screen for the Kindle

A [KOReader](https://koreader.rocks) add-on that turns an old Kindle into a kitchen recipe screen. Share a recipe page to one mail address, and it appears on the Kindle by itself, marked **New**.

Recipes stay on the Kindle. There is no server to run.

- [Sending a recipe](#sending-a-recipe)
- [Cooking](#cooking)
- [Finding and labeling](#finding-and-labeling)
- [Setup](#setup)
- [Reading photos (optional)](#reading-photos-optional)
- [Mail and WiFi](#mail-and-wifi)
- [Updates](#updates)
- [Settings](#settings)
- [If something doesn't arrive](#if-something-doesnt-arrive)
- [Tests](#tests)
- [Credits](#credits)

## Sending a recipe

On the recipe page, tap **Share**, pick the mail app, choose the recipe contact, and press **Send**.

These work too:

- **A typed recipe:** put the word `Ingredients` on its own line, then `Directions`.
- **A photo of a printed or handwritten recipe**, once [photo reading](#reading-photos-optional) is set up. Put all the pages of one recipe in one mail, and only one recipe in a mail.

The first mail from a new address asks once whether to accept recipes from it.

## Cooking

Wake the Kindle and tap a recipe. The first time, press **Keep** or **Remove**.

| To do this | Tap |
| --- | --- |
| Change the amounts, or switch to metric or grams | The line under the name |
| Make it a favorite | The star |
| Switch between the text and the table | The icon beside the star |
| Label, rename, edit or remove it, or set the brightness | The menu at the top right |

A page with no recipe data, like a blog post, is read from its text. Check such a recipe against the page.

### The table

The table shows a recipe the way [Cooking for Engineers](https://www.cookingforengineers.com) does, with the screen turned. Ingredients are on the left, and each step is a box to the right that spans what it works on.

It fills the whole screen. Tap the top for the name, the icons and the menu, and tap the table to hide them. The menu can also turn the screen the other way.

> [!NOTE]
> The boxes are worked out from the words of the steps, so they can be wrong.

## Finding and labeling

- **Search:** tap the magnifying glass to search names, ingredients and labels.
- **Filter:** **Show only** in the menu takes several tags and categories at once. It shows recipes that have every chosen tag and one of the chosen categories.
- **Label one recipe:** open it, and tap **Labels** in its menu to give it tags or a category.
- **Manage all labels:** **Labels** in the main menu shows them all. Pick one to choose its recipes from one list, to rename it, or to delete it.

## Setup

You need a Kindle that is already opened up and runs KOReader 2026.07 or newer.

1. Make a Gmail account that is only for recipes, and turn on 2-Step Verification.
2. Make an [app password](https://myaccount.google.com/apppasswords) for it.
3. Fill in a copy of `recipe-mail.txt` with the address and the app password.
4. Connect the Kindle by USB. Copy `recipescreen.koplugin` to `koreader/plugins`, and your `recipe-mail.txt` to the `koreader` folder. Then delete the filled-in copy from the computer.
5. Join the WiFi on the Kindle and start KOReader. Open **Tools**, **More tools**, **Recipes**.
6. In the menu at the top left, open **Settings**. Tap **Test the connection**, then **Open at start**.
7. Save the address as a contact on the family's phones.

> [!WARNING]
> The app password is stored as plain text on the Kindle. Whoever has it can get into that Google account, so use the account for nothing else, and never commit a filled-in `recipe-mail.txt`. If the Kindle goes missing, remove the app password at Google.

## Reading photos (optional)

Photos go to Google's Gemini, which sends back the text. Nothing is sent without a key.

1. Read [Google's terms](https://aistudio.google.com/docs/terms) first. They say adults only, and not for an app that people under 18 are likely to use. On a free key, Google may use the photos to improve its products, and people may look at them.
2. Signed in as the recipe account, [make a key](https://aistudio.google.com/docs/api-key) in Google AI Studio. Leave billing off, so it can't cost anything.
3. Save the key by itself in a text file named `gemini-key.txt`, and copy that to the `koreader` folder.
4. On the Kindle, tap **Settings**, then **Test the connection**.

The photo stays on the Kindle with the recipe. Tap **Show the photo** in the recipe's menu, and compare every amount before you press **Keep**.

- `[?]` marks what Gemini couldn't read. A line with `[?]` is never scaled or converted.
- When the free limit is used up, the recipe waits in the list as "Photo, not read yet", and the next check tries again.
- Gemini refuses to copy some published pages. Copy the text with Google Lens or Live Text instead, and paste it into a mail.
- iPhone photos in the HEIC format can be read, but the Kindle can't show them. Mail usually sends JPEG instead.
- Up to 6 photos and about 13 MB fit in one mail.

## Mail and WiFi

The add-on looks for mail when the recipe list opens and each time the Kindle wakes. WiFi goes on, the mail is read, and WiFi goes off. The list opens at once and never waits. **Check for new recipes** in the menu looks right away.

Updates and links also turn WiFi on by themselves, and off again.

The WiFi icon at the top right is black when connected and gray when not. Tap it to turn WiFi on yourself. It then stays on until you tap it again, or until the first mail check after the Kindle sleeps.

The add-on only reads the inbox. It never sends, changes or deletes mail.

## Updates

**Check for updates** in the menu gets the newest version from the `main` branch of this repository, then asks to restart KOReader. The repository has to be public.

- There is no version number to raise: whatever is on `main` is the newest version.
- Once a day, a check for new mail also looks for an update. It only adds a line to the list, and installs nothing.
- A download that is damaged or doesn't start is thrown away.
- Recipes and settings are kept outside the add-on, so they stay.

The version before the update stays in `koreader/recipescreen-previous`, and **Settings** has a button to go back to it. If Recipes is missing after an update, copy the contents of that folder over USB to `koreader/plugins/recipescreen.koplugin`.

## Settings

| Setting | What it does |
| --- | --- |
| Open at start | Opens Recipes when KOReader starts. |
| Sleep picture | Shows the cooking picture while the Kindle sleeps. Off brings back what KOReader showed before. |
| Who can send | Changes your answer about an address. |
| Test the connection | Checks WiFi, web pages and mail, and Gemini and Notion if they have keys. |
| Back up | Writes `koreader/recipes-backup.json`, to copy to a computer over USB. Photos are not in it: they are in `koreader/recipe-photos`, and still in the mailbox. |
| Restore a backup | Reads that file back. |
| Receive from a phone on this WiFi | Shows a code to scan, with no mail needed. |
| Add from USB | Reads recipe pages saved as `.html` in `koreader/recipes`. |
| Import from Notion | Copies links tagged Food. Needs a read-only key in `koreader/notion-key.txt`. |

To use another sleep picture, replace `koreader/recipe-sleep.png` with a picture of 1072 by 1448 pixels.

## If something doesn't arrive

- Look in the account's Spam folder. The Kindle reads the inbox only.
- Mail whose sender Gmail couldn't confirm is ignored without a word.
- "Couldn't read this one" shows the link and the reason. Paste the recipe's text into a mail instead.
- Check the date on the Kindle. A wrong date looks like a bad certificate.

## Tests

```sh
sh tests/run.sh
```

This checks the recipe rules, and runs the add-on with stand-ins for KOReader's screens, Gmail, Gemini, GitHub, a recipe site and Notion. It doesn't cover the real Kindle, Gmail or Gemini.

It needs LuaJIT, LuaSec, LuaSocket, lua-cjson, Node and OpenSSL.

## Credits

- Opening at start and keeping the reader awake follow the approach of [Lardo](https://github.com/ArturZurawski/lardo.koplugin) (MIT license, copyright 2026 az).
- The sleep picture is cut from [this picture on Unsplash](https://images.unsplash.com/vector-1761568686318-6c066a002be1) (Unsplash License).
