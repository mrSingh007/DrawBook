# DrawBook Privacy Policy

## Notebooks on your device

DrawBook stores notebooks, drawings, typed text, images you add, and imported PDF pages in the app’s private storage on your device. The app excludes its notebook directory from automatic device backups. Writing, drawing, and PDF annotation work offline without a DrawBook account. DrawBook uses no analytics, advertising, or tracking.

DrawBook recognizes handwriting on your device to search pages and turn handwriting into text. None of this is sent anywhere. The first search saves the recognized text of each page, including less likely readings, beside its drawing in the same private storage. Changing the ink on the page, or deleting the page or notebook, deletes it, and exports and backups don't include it.

If you export or share a notebook, PDF, or image, you choose where the copy goes. That destination can retain its own copy. Temporary export files remain in the app’s temporary storage until system cleanup.

## Optional Drawing AI

DrawBook operates no backend and the developer receives and retains no notebook content, AI requests or responses, or provider API keys from the app. In **AI configuration**, tap **Activate** to review what data the selected provider can access. Check the provider’s privacy and data security under your plan. Provider charges may apply. Tap **OK** to save and enable Drawing AI for the selected provider, model, and page image setting, or **Cancel** to close the form without saving. To use a different configuration, activate it first.

The app sends AI requests directly over HTTPS to the selected provider, using your API key to authenticate. The provider processes those requests to answer your prompt and suggest edits to the current page. OpenRouter may route the request to a separate model provider.

A request can include your prompt, recent conversation, current-page information, editable objects such as typed text and shapes, the position and size of images, and the results of AI page tools. When the model reads the page with its page tools, the request also includes text recognized from your handwriting on your device and simplified stroke coordinates. When **Send Page as Image to AI** is on, the model can request a rendered image of the current page with everything on it, including handwriting, drawings, text, photos, and imported PDFs.

The selected provider and any downstream model provider handle the data under their own terms, privacy policies, and applicable account settings. They may retain content or request metadata. See the provider documentation for retention periods, privacy controls, and deletion options.

- [OpenRouter Privacy Policy](https://openrouter.ai/privacy) and [model-provider logging and retention](https://openrouter.ai/docs/guides/privacy/provider-logging)
- [Ollama Cloud Privacy Policy](https://ollama.com/privacy)
- [Anthropic API data retention](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data)
- [OpenAI API data controls](https://developers.openai.com/api/docs/guides/your-data)

## Your controls and deletion options

- Delete a page or notebook in DrawBook to remove its local copy. Deleting the app removes its local notebooks. Manage copies you exported separately.
- DrawBook keeps chat history in memory. Choose **New thread** to clear it. AI edits saved to the page remain part of the notebook.
- Version 1.1 asks for permission once more, because a request can now also include information about images you added. Drawing AI sends nothing until you confirm again, and the library shows **Confirm Drawing AI again** until then.
- To withdraw permission and stop future requests, tap **Deactivate** for the active configuration in **AI configuration**. DrawBook keeps the saved API key. You can also turn off page images and activate the configuration for chat without images.
- DrawBook stores provider API keys in the device’s Keychain. To delete a key, select its provider in **AI configuration** and tap **Remove Saved API Key**.
- Contact the provider that processed a request to exercise privacy rights or request deletion of data it already received.

## Privacy questions

The privacy policy of the App Store version names the controller and how to reach them: [DrawBook privacy policy](https://kevin-damiani.de/en/#privacy-drawbook). Please send privacy questions there and not to the public issue tracker.
