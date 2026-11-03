

document.addEventListener("submit", function (event) {
    var form = event.target;


    var message = form.getAttribute("data-confirm");
    var status = form.querySelector("select[name='new_status']");
    if (!message && status && status.value === "CLOSED") {
        message = "CLOSED is final and cannot be undone. Continue?";
    }
    if (message && !window.confirm(message)) {
        event.preventDefault();
        return;
    }


    if (form.method.toLowerCase() === "post") {
        var button = form.querySelector("button[type='submit']");
        if (button) {
            button.setAttribute("data-label", button.textContent);
            button.disabled = true;
            button.textContent = "Saving…";
        }
    }
});


window.addEventListener("pageshow", function () {
    document.querySelectorAll("button[type='submit'][disabled]").forEach(function (button) {
        button.disabled = false;
        button.textContent = button.getAttribute("data-label") || button.textContent;
    });
});
