FROM python:3.11-slim

WORKDIR /app

# Copy the server script into the container
COPY server.py .

# Expose the port the app runs on
EXPOSE 8080

# Run the script unbuffered so logs appear instantly in your terminal
CMD ["python", "-u", "server.py"]