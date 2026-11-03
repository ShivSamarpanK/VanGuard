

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
            button.textContent = "Saving...";
        }
    }
});


window.addEventListener("pageshow", function () {
    document.querySelectorAll("button[type='submit'][disabled]").forEach(function (button) {
        button.disabled = false;
        button.textContent = button.getAttribute("data-label") || button.textContent;
    });
});

window.updateSimulationStatus = function (status) {
    var indicator = document.getElementById("simulation-status");
    if (!indicator) {
        return;
    }
    indicator.textContent = status.active
        ? "LIVE TRANSACTION SIMULATION ACTIVE"
        : "LIVE TRANSACTION SIMULATION INACTIVE";
    indicator.classList.toggle("inactive", !status.active);
    if (status.last_generated_at) {
        indicator.textContent += " | Last generated: " + status.last_generated_at;
        indicator.setAttribute(
            "title",
            "Last generated transaction: " + status.last_generated_at
        );
    }
};

function refreshSimulationStatus() {
    var script = document.createElement("script");
    script.src = "/simulation-status.js?t=" + Date.now();
    script.async = true;
    document.head.appendChild(script);
}

refreshSimulationStatus();
window.setInterval(refreshSimulationStatus, 15000);

if (["/", "/transactions", "/alerts"].indexOf(window.location.pathname) !== -1) {
    window.setInterval(function () {
        window.location.reload();
    }, 30000);
}
