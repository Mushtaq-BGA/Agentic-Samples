import asyncio
import argparse
from openai import AsyncOpenAI

# Setup OpenAI-compatible async client
client = AsyncOpenAI(
    api_key="EMPTY",  # or "EMPTY" if your server doesn't need one
    base_url="http://localhost:8001/v1",  # update to your vLLM endpoint
)

MODEL1 = "meta-llama/Llama-3.1-8B-Instruct"  # Default model name, can be overridden
MODEL2 = "Qwen/Qwen3-4B"  # Default model name, can be overridden

async def generate_streamed_response(query: str, model_name: str = MODEL2, max_tokens: int = 128) -> str:
    full_response = ""

    # Stream response
    stream = await client.chat.completions.create(
        model=model_name,
        messages=[
            {"role": "system", "content": "You are a helpful assistant."},
            {"role": "user", "content": query},
        ],
        stream=True,
        max_tokens=max_tokens,
    )

    # Collect content chunks
    async for chunk in stream:
        delta = chunk.choices[0].delta
        if delta and delta.content:
            full_response += delta.content
            print(delta.content, end="", flush=True)  # Optional: live output

    return full_response


# Example usage
if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="OpenAI-compatible client for vLLM")
    parser.add_argument("-q", "--query", default="what is genai", help="The query to send to the model (default: 'what is genai')")
    parser.add_argument("-m", "--model", default=MODEL2, help=f"Model name to use (default: {MODEL2})")
    parser.add_argument("-u", "--base-url", default="http://localhost:8001/v1", help="Base URL for the vLLM server")
    parser.add_argument("-t", "--max-tokens", type=int, default=128, help="Maximum number of tokens to generate (default: 128)")
    
    args = parser.parse_args()
    
    # Update client base_url if provided
    if args.base_url != "http://localhost:8001/v1":
        client.base_url = args.base_url
    
    async def main():
        # Get query from command line argument or use default
        if args.query:
            user_query = args.query
        else:
            user_query = "what is genai"
        
        print(f"Query: {user_query}")
        print("Response: ", end="", flush=True)
        result = await generate_streamed_response(user_query, args.model, args.max_tokens)
        print("\n")  # Add newline after streaming response

    asyncio.run(main())
