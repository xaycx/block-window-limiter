# Deployment checklist

- Compile with solc 0.8.20 or newer.
- Deploy with a non-zero default limit and window.
- Confirm `admin()` is the intended operator.
- Set custom policies for high-volume accounts if needed.
- Pause the contract before changing policy during an incident.
- Verify `previewAction` against a known account after deployment.
