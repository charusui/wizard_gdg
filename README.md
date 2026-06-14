# WizardApp (Gemini Live AI Voice Client)

This project is a Flutter application featuring a real-time, bidirectional voice AI client built on top of Google's Gemini 3.1 Live API. It includes both the Flutter mobile frontend and a FastAPI bridging server.

## Architecture

The project consists of two main components:
1. **Flutter Mobile Client (`lib/main.dart`)**: A mobile application that handles raw microphone data, voice activity detection (VAD), and audio playback using a custom carousel audio engine.
2. **FastAPI Bridging Server (`lib/main.py`)**: A Python WebSocket server that securely acts as a bridge between the Flutter client and the Gemini Live API, injecting system instructions and handling binary conversions.

## Prerequisites

- **Flutter SDK**: `^3.9.2` or later
- **Python**: `3.9` or later
- **Google Gemini API Key**: Ensure your API key has access to the `gemini-3.1-flash-live-preview` model.

## Setup Instructions

### 1. Backend Server Setup (Local)

The Python bridging server can be hosted locally for development.

1. Install backend dependencies (FastAPI, uvicorn, websockets):
   ```bash
   pip install fastapi uvicorn websockets
   ```
2. Set your Gemini API key as an environment variable:
   ```bash
   export GEMINI_API_KEY="your_api_key_here"
   ```
   *(On Windows use `set GEMINI_API_KEY=your_api_key_here` or `$env:GEMINI_API_KEY="your_api_key_here"`)*
3. Run the FastAPI server:
   ```bash
   uvicorn lib.main:app --host 0.0.0.0 --port 8000
   ```

### 1.b. Backend Server Setup (Hugging Face Spaces)

To deploy the backend to a free Hugging Face Space so it is accessible from anywhere:

1. Create a new **Docker** Space on Hugging Face.
2. Go to your Space's **Settings** and add a New Secret: 
   - Name: `GEMINI_API_KEY`
   - Value: `your_gemini_api_key_here`
3. Upload your `lib/main.py` into a folder named `lib/` inside your Space repository.
4. Create a `requirements.txt` in the root of your Space containing:
   ```text
   fastapi
   uvicorn
   websockets
   ```
5. Create a `Dockerfile` in the root of your Space containing:
   ```dockerfile
   FROM python:3.9
   WORKDIR /code
   COPY ./requirements.txt /code/requirements.txt
   RUN pip install --no-cache-dir --upgrade -r /code/requirements.txt
   COPY ./lib /code/lib
   CMD ["uvicorn", "lib.main:app", "--host", "0.0.0.0", "--port", "7860"]
   ```
6. Once the Space builds successfully, update `_wsUrl` in your Flutter app's `lib/main.dart` to point to your new Space URL:
   `final String _wsUrl = 'wss://YOUR-USERNAME-SPACENAME.hf.space/ws/gemini';`

### 2. Flutter App Setup

1. Open `lib/main.dart`.
2. Locate the WebSocket URL variable (`_wsUrl`):
   ```dart
   final String _wsUrl = 'wss://YOUR_HUGGINGFACE_URL_HERE/ws/gemini';
   ```
3. Replace `'wss://YOUR_HUGGINGFACE_URL_HERE/ws/gemini'` with the actual WebSocket URL where your Python backend is hosted (e.g., `'ws://10.0.2.2:8000/ws/gemini'` if running locally on an Android emulator).
4. Get dependencies and run the app:
   ```bash
   flutter pub get
   flutter run
   ```

## Customizing the AI Personality

You can customize the persona of the AI by modifying the `systemInstruction` in `lib/main.py`. The current configuration features a custom dynamic tech mentor persona (Charon) complete with specialized knowledge base parameters.
