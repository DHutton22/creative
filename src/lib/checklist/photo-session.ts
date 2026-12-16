export class PhotoSession {
  private generation = 0;

  begin(): number {
    return ++this.generation;
  }

  cancel(): void {
    this.generation++;
  }

  isCurrent(generation: number): boolean {
    return this.generation === generation;
  }
}
