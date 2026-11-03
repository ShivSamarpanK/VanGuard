// VanGuard — small progressive enhancements. The app works fully without JavaScript.
// This file never loads or sends business data; every form submits normally to Flask.

document.addEventListener("submit", function (event) {
    var form = event.target;

    // Ask before irreversible actions (forms marked with data-confirm, or a CLOSED choice).
    var message = form.getAttribute("data-confirm");
    var status = form.querySelector("select[name='new_status']");
    if (!message && status && status.value === "CLOSED") {
        message = "CLOSED is final and cannot be undone. Continue?";
    }
    if (message && !window.confirm(message)) {
        event.preventDefault();
        return;
    }

    // Loading state: stop double submits of state-changing forms.
    if (form.method.toLowerCase() === "post") {
        var button = form.querySelector("button[type='submit']");
        if (button) {
            button.setAttribute("data-label", button.textContent);
            button.disabled = true;
            button.textContent = "Saving…";
        }
    }
});

// Returning with the Back button can restore a page from cache with its button still disabled.
window.addEventListener("pageshow", function () {
    document.querySelectorAll("button[type='submit'][disabled]").forEach(function (button) {
        button.disabled = false;
        button.textContent = button.getAttribute("data-label") || button.textContent;
    });
});
