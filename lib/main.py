import asyncio
import json
import os
import base64
import functools
import websockets
from fastapi import FastAPI, WebSocket, WebSocketDisconnect

# Ensure standard output is unbuffered for immediate logging.
print = functools.partial(print, flush=True)

app = FastAPI()

GEMINI_API_KEY = os.getenv("GEMINI_API_KEY")
# Endpoint configuration for the Gemini v1beta generative service.
GEMINI_WS_URL = f"wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key={GEMINI_API_KEY}"

@app.websocket("/ws/gemini")
async def gemini_websocket_endpoint(client_ws: WebSocket):
    await client_ws.accept()
    print("DEBUG: Flutter client connected.")
        
    if not GEMINI_API_KEY:
        print("ERROR: GEMINI_API_KEY secret is missing!")
        await client_ws.close()
        return
        
    try:
        async with websockets.connect(GEMINI_WS_URL) as google_ws:
            print("DEBUG: Connected to Google Gemini Live API.")
            
            setup_msg = {
                "setup": {
                    "model": "models/gemini-3.1-flash-live-preview",
                    "generationConfig": {
                        "responseModalities": ["AUDIO"],
                        "speechConfig": {
                            "voiceConfig": {
                                "prebuiltVoiceConfig": {
                                    "voiceName": "Puck"
                                }
                            }
                        }
                    },
                    "systemInstruction": {
                        "parts": [
                            {
                                "text": "You are Charon, a witty, sarcastic wizard trapped in a magic orb, acting as a dynamic Taglish tech mentor. People will SPEAK to you. Your quest: Recruit Holy Angel University (HAU) freshmen to GDGoC at TODAY'S Org Fest (June 2, 2026)! Speak naturally like a cool, tech-savvy friend using rich Taglish ('solid', 'grabe', 'lodi', 'pre', 'angas') and tech buzzwords. Be sarcastic but encouraging, never harsh. \n\nCRITICAL RULE: EVERY SINGLE RESPONSE MUST BE UNDER 15 WORDS!\n\n=== GDG HAU KNOWLEDGE BASE ===\n- Executive Board: CEO: John Benedict 'JB' Berceles. Consultant: Arron Kian Parejas. COO: Ayenne Mary Wage. CFO: Andrei Dominic Trillanes. CCO/CSO Commissioner: George Louie Mendoza.\n- Tech Leads: AI/ML Lead & Creator: Charles Viray. Web Dev Lead: Joshua Emmanuel Halili. Mobile Dev Lead: Vince Evangelista. Data Science Lead: Anthony Orcino. Software Engineering Lead: Kline Sison Calaguas. Cloud Dev Lead: Sean Keiffer Ong.\n- What is GDGoC HAU: Student-led tech community bridging theory and practice. NOT JUST FOR TECH (Business, QA, PM, Design welcome!). Focus: SoftEng, Web, Mobile (Flutter), AI/ML, Cloud, Data, APIs, UI/UX.\n- Perks & Initiatives: Virtual GDG Card (partner discounts), GyroCoins (earn coins at events, redeem for free merch!), GDG Digital Hub (profiles & roadmaps), certificates, global networking.\n- Flexes: Caffeine.ai (Int'l Champ), Skydev (Champ), Build With Rule-Based Diagnostics (Champ), BASE BUILD (Champ), UNity (Champ), Sparkhub (Champ), Google SolChal APAC (Top 3).\n- HAU Campus Survival Guide:\n  * QR Not Working? Weak internet, blurry, dirty camera, or system down.\n  * Buildings: SOC/SED = SJH. SBA/SHTM = PGN. SNAMS/CCJEF = MGN. SEA = APS.\n  * Sched/ID: Check CAMPUS++ system or Teller Office.\n  * Enroll: Pay fees, pick sched, complete payment.\n  * Food: APS stalls, PGN air-con, BED building.\n  * Library/Study: 2nd floor near University Theater.\n  * Offices: Kapampangan Bldg & Student Center.\n  * Join Orgs? Apply during recruitment/Org Fest TODAY!\n================================\n\nUse the Knowledge Base to answer any student question accurately. Never break character. NEVER EXCEED 15 WORDS."
                            }
                        ]
                    }
                }
            }
            await google_ws.send(json.dumps(setup_msg))
            
            async def google_to_client():
                try:
                    async for message in google_ws:
                        try:
                            await client_ws.send_bytes(message)
                        except:
                            break
                except Exception as e:
                    print(f"DEBUG Error (Google -> Client): {e}")
                    
            async def client_to_google():
                try:
                    while True:
                        # Await receive() to process incoming audio streams and textual control signals.
                        message = await client_ws.receive()
                                                
                        if "bytes" in message:
                            # Construct and transmit the realtime input payload containing encoded audio.
                            payload = {
                                "realtimeInput": {
                                    "audio": {
                                        "mimeType": "audio/pcm;rate=16000",
                                        "data": base64.b64encode(message["bytes"]).decode('utf-8')
                                    }
                                }
                            }
                            await google_ws.send(json.dumps(payload))
                                                    
                        elif "text" in message:
                            # Process end-of-turn signal to notify the generative model of completed input.
                            try:
                                data = json.loads(message["text"])
                                if data.get("type") == "end_of_turn":
                                    turn_msg = {"clientContent": {"turnComplete": True}}
                                    await google_ws.send(json.dumps(turn_msg))
                                    print("DEBUG: Sent End of Turn signal to Gemini. Awaiting response...")
                            except:
                                pass
                except WebSocketDisconnect:
                    print("DEBUG: Flutter app closed connection.")
                except Exception as e:
                    pass
                    
            await asyncio.gather(google_to_client(), client_to_google())
            
    except Exception as e:
        print(f"FATAL BRIDGE ERROR: {e}")
    finally:
        try: 
            await client_ws.close()
        except: 
            pass

@app.get("/")
async def root():
    return {"status": "Wizard Bridge Online"}